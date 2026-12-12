import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { afterEach, beforeEach, describe, it } from "node:test";
import { MockLanguageModelV4 } from "ai/test";
import type { ModelFactory } from "../lib/models.js";
import { findProblem } from "../lib/problems.js";
import { sealKeyFor, sealReference } from "../lib/seal.js";
import { SCRIPTED_CORRECTION } from "../lib/teach-correct.js";
import { handleTeach } from "../lib/teach.js";
import { captureLogs, deps, FIXED_NOW, liveEnv, makePng, post, reply, TOKEN } from "./helpers.js";

let logs: ReturnType<typeof captureLogs>;
beforeEach(() => {
  logs = captureLogs();
});
afterEach(() => logs.restore());

const KEY_HEX = randomBytes(32).toString("hex");
const env = () => liveEnv({ TEACH_SEAL_KEY: KEY_HEX });
const lastLog = () => logs.lines.at(-1)!;
const eventLogs = (name: string) => logs.lines.filter((l) => l.event === name);

const COURSE = "bc-math-9";
const BANK_ID = "u3-04";
const STATEMENT = "2x + 3 = 11";
const SCRIPTED = { APP_ACCESS_TOKEN: TOKEN, TUTOR_SCRIPTED: "1" };

// Strings that stand for the student's page, the model's reading of it and its advice. None may reach a log line.
const LINE_ONE = "LINEONE-as-read 2x = 8";
const LINE_TWO = "LINETWO-as-read x = 5";
const REPLACEMENT = "REPLACEMENT-4";
const EXPLANATION = "EXPLANATION-the last number slipped";

const j = (value: unknown) => JSON.stringify(value);
const diagnosis = (overrides: Record<string, unknown> = {}) => j({ earlier_lines: [LINE_ONE], flagged_line_as_read: LINE_TWO, slip_found: true, tags: [2], replacement: REPLACEMENT, explanation: EXPLANATION, ...overrides });
const verdict = (strike: boolean, edit: boolean) => j({ strike_covers_the_slip: strike, edited_line_is_right: edit });
const TAGS = [
  { id: 1, x: 40, y: 200, w: 30, h: 30 },
  { id: 2, x: 90, y: 200, w: 30, h: 30 },
  { id: 3, x: 140, y: 200, w: 30, h: 30 },
];
const IMAGE = makePng(800, 600);

// The picture as the provider receives it: bytes, base64 text or a {type: "data"} wrapper around either.
const fileBytes = (data: unknown): number => {
  const inner = typeof data === "object" && data !== null && "data" in data ? (data as { data: unknown }).data : data;
  return typeof inner === "string" ? Buffer.from(inner, "base64").length : inner instanceof Uint8Array ? inner.length : -1;
};

// A fake provider that answers by which call is asking (the two system prompts name the role) and keeps every call, picture included.
type Call = { role: "diagnose" | "check"; system: string; user: string; files: { mediaType: string; bytes: number }[]; model: string };
function fakeCorrector(answers: { diagnose: string | (() => string); check?: string | (() => string) }) {
  const calls: Call[] = [];
  const language = new MockLanguageModelV4({
    doGenerate: async (options) => {
      const system = options.prompt.filter((m) => m.role === "system").map((m) => String(m.content)).join("\n");
      const parts = options.prompt.filter((m) => m.role === "user").flatMap((m) => (Array.isArray(m.content) ? m.content : []));
      const user = parts.map((p) => (p.type === "text" ? p.text : "")).join("\n");
      const files = parts.flatMap((p) => (p.type === "file" ? [{ mediaType: p.mediaType, bytes: fileBytes(p.data) }] : []));
      const role = system.includes("You check one proposed edit") ? "check" : "diagnose";
      calls.push({ role, system, user, files, model: language.modelId });
      const answer = answers[role];
      if (answer === undefined) throw new Error(`no answer set for ${role}`);
      const text = typeof answer === "function" ? answer() : answer;
      return {
        content: [{ type: "text", text }],
        finishReason: { unified: "stop", raw: "stop" },
        usage: { inputTokens: { total: 100, noCache: 100, cacheRead: 0, cacheWrite: 0 }, outputTokens: { total: 50, text: 50, reasoning: 0 } },
        warnings: [],
      };
    },
  });
  const models: ModelFactory = {
    language: () => language,
    transcription: () => {
      throw new Error("no transcription model expected");
    },
    speech: () => {
      throw new Error("no speech model expected");
    },
  };
  return { models, calls };
}

const body = (overrides: Record<string, unknown> = {}) => ({
  action: "correct",
  session_id: "s1",
  course: COURSE,
  problem_id: BANK_ID,
  drawing_revision: 9,
  image_png_base64: IMAGE,
  flagged_line: 2,
  tags: TAGS,
  ...overrides,
});
const run = (b: unknown, models: ModelFactory, e = env()) => handleTeach(post("/api/teach", b), deps(e, models));

describe("POST /api/teach: correct, accepted", () => {
  it("accepts when the diagnosis is a real slip and both checks pass: returns the tags, the replacement and the explanation, echoes the revision", async () => {
    const { models, calls } = fakeCorrector({ diagnose: diagnosis(), check: verdict(true, true) });
    const r = await reply(await run(body(), models));
    assert.equal(r.status, 200);
    assert.deepEqual(r.json.correction, { tags: [2], replacement: REPLACEMENT, explanation: EXPLANATION });
    assert.deepEqual([r.json.reason, r.json.drawing_revision, r.json.model], [null, 9, "gpt-6.1-sol"]);
    assert.ok(typeof r.json.latency_ms === "number" && typeof r.json.request_id === "string");
    assert.deepEqual(calls.map((c) => c.role), ["diagnose", "check"]);
    assert.deepEqual(calls.map((c) => c.model), ["mock-model-id", "mock-model-id"]);
    const entry = lastLog();
    assert.deepEqual(
      [entry.action, entry.kind, entry.checker, entry.reason, entry.flagged_line, entry.tag_count, entry.slip_found, entry.strike_ok, entry.edit_ok, entry.tags_returned, entry.replacement_chars, entry.model, entry.level],
      ["correct", "bank", "accepted", "correction_checked", 2, 3, true, true, true, 1, REPLACEMENT.length, "gpt-6.1-sol", "advanced"],
    );
    assert.equal(entry.image_bytes, 2000);
    assert.ok(typeof entry.est_cost_usd === "number" && entry.est_cost_usd > 0);
    for (const prefix of ["diagnose_", "check_"]) assert.equal(entry[`${prefix}input_tokens`], 100, prefix);
    assert.equal(entry.counted_kind, "question");
  });

  it("the page picture reaches both calls, as the same PNG", async () => {
    const { models, calls } = fakeCorrector({ diagnose: diagnosis(), check: verdict(true, true) });
    await run(body(), models);
    assert.equal(calls.length, 2);
    for (const c of calls) assert.deepEqual(c.files, [{ mediaType: "image/png", bytes: 2000 }], c.role);
  });

  it("call 1 gets the statement, the reference solution for its eyes only, the flagged line and every tag box; call 2 gets a fresh prompt that does not hold call 1's explanation or its system text", async () => {
    const { models, calls } = fakeCorrector({ diagnose: diagnosis(), check: verdict(true, true) });
    await run(body(), models);
    const [one, two] = calls as [Call, Call];
    const bank = findProblem(BANK_ID)!;
    assert.ok(one.user.includes(bank.prompt_plain));
    assert.match(one.user, /Reference worked solution \(for your eyes only; never reveal it\)/);
    assert.ok(one.user.includes(bank.final_answer));
    assert.match(one.user, /The flagged line is line 2\./);
    for (const t of TAGS) assert.ok(one.user.includes(`- tag ${t.id}: box x=${t.x} y=${t.y} w=${t.w} h=${t.h}`), `tag ${t.id}`);

    assert.ok(two.user.includes(bank.prompt_plain));
    assert.ok(two.user.includes(`- line 1: ${LINE_ONE}`));
    assert.ok(two.user.includes(`The flagged line, as read: ${LINE_TWO}`));
    assert.ok(two.user.includes(`would write in place of the struck ink: ${REPLACEMENT}`));
    assert.ok(two.user.includes("- tag 2: box x=90 y=200 w=30 h=30"));
    assert.ok(!two.user.includes("- tag 1:") && !two.user.includes("- tag 3:"), "only the chosen tags");
    // The check is told nobody's reasoning, and does not get the answer key.
    for (const secret of [EXPLANATION, "Reference worked solution", bank.final_answer]) assert.ok(!two.user.includes(secret) && !two.system.includes(secret), secret);
    assert.notEqual(one.system, two.system);
  });

  it("an own problem has no reference: call 1 says the model solves it itself", async () => {
    const { models, calls } = fakeCorrector({ diagnose: diagnosis(), check: verdict(true, true) });
    const r = await reply(await run(body({ problem_id: `own:${COURSE}`, problem_text: STATEMENT }), models));
    assert.equal(r.status, 200);
    assert.match(calls[0]!.user, /There is no reference solution/);
    assert.doesNotMatch(calls[0]!.user, /Reference worked solution/);
    assert.ok(calls[0]!.user.includes(STATEMENT));
    assert.equal(lastLog().kind, "own");
  });

  it("a practice problem (sealed reference) gives call 1 its checked solution", async () => {
    const ref = sealReference(sealKeyFor(env())!, { course: COURSE, worked_solution: ["2x = 8", "x = 4"], final_answer: "x = 4" }, STATEMENT, FIXED_NOW);
    const { models, calls } = fakeCorrector({ diagnose: diagnosis(), check: verdict(true, true) });
    const r = await reply(await run(body({ problem_id: `own:${COURSE}`, problem_text: STATEMENT, problem_ref: ref }), models));
    assert.equal(r.status, 200);
    assert.match(calls[0]!.user, /Reference worked solution/);
    assert.deepEqual([lastLog().kind, lastLog().reference], ["practice", "accepted"]);
  });

  it("a tag listed twice is struck once", async () => {
    const { models } = fakeCorrector({ diagnose: diagnosis({ tags: [2, 2, 1] }), check: verdict(true, true) });
    const r = await reply(await run(body(), models));
    assert.deepEqual((r.json.correction as { tags: number[] }).tags, [2, 1]);
  });
});

describe("POST /api/teach: correct, no slip and refusals", () => {
  it("no_slip_found: 200 correction null, and call 2 is not paid for", async () => {
    const { models, calls } = fakeCorrector({ diagnose: diagnosis({ slip_found: false, tags: [], replacement: "", explanation: "" }) });
    const r = await reply(await run(body(), models));
    assert.equal(r.status, 200);
    assert.deepEqual([r.json.correction, r.json.reason, r.json.drawing_revision], [null, "no_slip_found", 9]);
    assert.deepEqual(calls.map((c) => c.role), ["diagnose"]);
    assert.deepEqual([lastLog().checker, lastLog().slip_found, lastLog().reason], ["no_slip_found", false, "correct_no_slip_found"]);
    assert.equal(eventLogs("correct_no_slip_found").length, 1);
    assert.ok(!("strike_ok" in lastLog()));
  });

  // Each refusal is 200 not_checked, never an error and never a correction. "calls" is how many model calls were paid for.
  const refusals: { name: string; diagnose: string; check?: string; calls: number; checker: string }[] = [
    { name: "a tag id the request did not send", diagnose: diagnosis({ tags: [2, 9] }), calls: 1, checker: "bad_tags" },
    { name: "a tag id of 0", diagnose: diagnosis({ tags: [0] }), calls: 1, checker: "bad_tags" },
    { name: "slip found with no tags", diagnose: diagnosis({ tags: [] }), calls: 1, checker: "no_tags" },
    { name: "an empty replacement", diagnose: diagnosis({ replacement: "  " }), calls: 1, checker: "empty_replacement" },
    { name: "a replacement that is the old line", diagnose: diagnosis({ replacement: `  ${LINE_TWO.replace(" ", "  ")}` }), calls: 1, checker: "same_as_line" },
    { name: "a check that says the strike is not exact", diagnose: diagnosis(), check: verdict(false, true), calls: 2, checker: "strike_not_exact" },
    { name: "a check that says the edited line is not right", diagnose: diagnosis(), check: verdict(true, false), calls: 2, checker: "edit_not_right" },
    { name: "both checks false", diagnose: diagnosis(), check: verdict(false, false), calls: 2, checker: "strike_not_exact" },
    { name: "a diagnosis that is not JSON", diagnose: "I think line two is wrong", calls: 1, checker: "malformed" },
    { name: "a diagnosis missing a field", diagnose: j({ slip_found: true, tags: [2] }), calls: 1, checker: "malformed" },
    { name: "too many tags", diagnose: diagnosis({ tags: [1, 2, 3, 4, 5, 6, 7] }), calls: 1, checker: "malformed" },
    { name: "a replacement over 120 characters", diagnose: diagnosis({ replacement: "r".repeat(121) }), calls: 1, checker: "malformed" },
    { name: "an explanation over 200 characters", diagnose: diagnosis({ explanation: "e".repeat(201) }), calls: 1, checker: "malformed" },
    { name: "a check that is not JSON", diagnose: diagnosis(), check: "yes", calls: 2, checker: "check_malformed" },
    { name: "a check missing a boolean", diagnose: diagnosis(), check: j({ strike_covers_the_slip: true }), calls: 2, checker: "check_malformed" },
  ];
  for (const refusal of refusals) {
    it(`not_checked: ${refusal.name}`, async () => {
      const { models, calls } = fakeCorrector({ diagnose: refusal.diagnose, check: refusal.check });
      const r = await reply(await run(body(), models));
      assert.equal(r.status, 200);
      assert.deepEqual([r.json.correction, r.json.reason, r.json.drawing_revision], [null, "not_checked", 9]);
      assert.equal(calls.length, refusal.calls);
      assert.deepEqual([lastLog().checker, lastLog().reason], [refusal.checker, "correct_not_checked"]);
      const events = eventLogs("correct_not_checked");
      assert.equal(events.length, 1);
      assert.equal(events[0]!.checker, refusal.checker);
    });
  }

  it("a provider failure in call 1 or call 2 is the usual 502 model_error with a label, not a refusal; nothing is retried by the handler", async () => {
    const boom = () => {
      throw new Error("boom with a secret in it");
    };
    const first = fakeCorrector({ diagnose: boom });
    const r1 = await reply(await run(body(), first.models));
    assert.deepEqual([r1.status, r1.json.error, r1.json.correction], [502, "model_error", undefined]);
    const second = fakeCorrector({ diagnose: diagnosis(), check: boom });
    const r2 = await reply(await run(body(), second.models));
    assert.deepEqual([r2.status, r2.json.error], [502, "model_error"]);
    assert.equal(second.calls.filter((c) => c.role === "diagnose").length, 1, "call 1 is not repeated");
    assert.ok(!logs.raw.join("\n").includes("boom with a secret"));
  });
});

describe("POST /api/teach: correct, request validation", () => {
  const bad: [string, Record<string, unknown>][] = [
    ["no tags", { tags: [] }],
    ["13 tags", { tags: Array.from({ length: 13 }, (_, i) => ({ id: (i % 12) + 1, x: 0, y: 0, w: 1, h: 1 })) }],
    ["a tag id of 0", { tags: [{ id: 0, x: 0, y: 0, w: 1, h: 1 }] }],
    ["a tag id of 13", { tags: [{ id: 13, x: 0, y: 0, w: 1, h: 1 }] }],
    ["a tag with no box", { tags: [{ id: 1, x: 0, y: 0, w: 1 }] }],
    ["a tag box that is text", { tags: [{ id: 1, x: "0", y: 0, w: 1, h: 1 }] }],
    ["flagged_line 0", { flagged_line: 0 }],
    ["a fractional flagged_line", { flagged_line: 1.5 }],
    ["flagged_line missing", { flagged_line: undefined }],
    ["drawing_revision missing", { drawing_revision: undefined }],
    ["a negative drawing_revision", { drawing_revision: -1 }],
    ["no picture", { image_png_base64: undefined }],
    ["an empty picture", { image_png_base64: "" }],
    ["a course that is not a string", { course: 4 }],
  ];
  for (const [name, overrides] of bad) {
    it(`422 invalid_request for ${name}`, async () => {
      const { models, calls } = fakeCorrector({ diagnose: diagnosis(), check: verdict(true, true) });
      const r = await reply(await run(body(overrides), models));
      assert.deepEqual([r.status, r.json.error], [422, "invalid_request"]);
      assert.equal(calls.length, 0);
    });
  }

  it("an oversize picture is 422 invalid_image, an unknown problem 422 unknown_problem, an unknown course 422 unknown_course, a bad or old reference 422 practice_expired: all before any model call", async () => {
    const { models, calls } = fakeCorrector({ diagnose: diagnosis(), check: verdict(true, true) });
    const big = await reply(await run(body({ image_png_base64: makePng(800, 600, 410_000) }), models));
    assert.deepEqual([big.status, big.json.error], [422, "invalid_image"]);
    const tall = await reply(await run(body({ image_png_base64: makePng(800, 1025) }), models));
    assert.deepEqual([tall.status, tall.json.error], [422, "invalid_image"]);
    const unknown = await reply(await run(body({ problem_id: "nope" }), models));
    assert.deepEqual([unknown.status, unknown.json.error], [422, "unknown_problem"]);
    const course = await reply(await run(body({ course: "no-such-course" }), models));
    assert.deepEqual([course.status, course.json.error], [422, "unknown_course"]);
    const noText = await reply(await run(body({ problem_id: `own:${COURSE}` }), models));
    assert.deepEqual([noText.status, noText.json.error], [422, "invalid_request"]);
    const junk = await reply(await run(body({ problem_id: `own:${COURSE}`, problem_text: STATEMENT, problem_ref: "junk" }), models));
    assert.deepEqual([junk.status, junk.json.error], [422, "practice_expired"]);
    assert.equal(calls.length, 0);
  });

  it("is behind the gate: no code is 401", async () => {
    const r = await handleTeach(post("/api/teach", body(), null), deps(env()));
    assert.equal(r.status, 401);
  });
});

describe("POST /api/teach: correct, scripted and logging", () => {
  it("scripted mode returns the fixed correction with no key and no model call, echoing the revision, and still validates", async () => {
    const r = await reply(await handleTeach(post("/api/teach", body()), deps(SCRIPTED)));
    assert.equal(r.status, 200);
    assert.deepEqual(r.json.correction, SCRIPTED_CORRECTION);
    assert.deepEqual(SCRIPTED_CORRECTION, { tags: [1], replacement: "x = 4", explanation: "The last number is not what the line before gives you." });
    assert.deepEqual([r.json.reason, r.json.model, r.json.drawing_revision], [null, "scripted", 9]);
    assert.deepEqual([lastLog().reason, lastLog().counted_kind], ["scripted_correction", "question"]);
    const bad = await reply(await handleTeach(post("/api/teach", body({ tags: [] })), deps(SCRIPTED)));
    assert.equal(bad.status, 422);
  });

  it("missing key is 503 missing_key before any model call", async () => {
    const r = await reply(await handleTeach(post("/api/teach", body()), deps({ APP_ACCESS_TOKEN: TOKEN })));
    assert.deepEqual([r.status, r.json.error, r.json.reason], [503, "missing_key", "OPENAI_API_KEY is not set"]);
  });

  it("the log line holds counts and labels only: never the statement, the lines as read, the replacement, the explanation, the tag boxes, the token or the key", async () => {
    const own = `own:${COURSE}`;
    const secretStatement = "SECRETSTATEMENT 7y = 21";
    for (const [answers, label] of [
      [{ diagnose: diagnosis(), check: verdict(true, true) }, "accepted"],
      [{ diagnose: diagnosis(), check: verdict(true, false) }, "not checked"],
      [{ diagnose: diagnosis({ slip_found: false, tags: [] }) }, "no slip"],
    ] as const) {
      const { models } = fakeCorrector(answers);
      await run(body({ problem_id: own, problem_text: secretStatement }), models);
      assert.ok(lastLog().request_id, label);
    }
    assert.equal(logs.lines.filter((l) => l.status !== undefined).length, 3, "one request line each");
    const all = logs.raw.join("\n");
    for (const secret of [secretStatement, "SECRETSTATEMENT", LINE_ONE, LINE_TWO, REPLACEMENT, EXPLANATION, TOKEN, "x=90", IMAGE.slice(0, 40)]) assert.ok(!all.includes(secret), `log must not contain ${secret}`);
  });
});
