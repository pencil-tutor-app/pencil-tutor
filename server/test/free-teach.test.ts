import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { afterEach, beforeEach, describe, it } from "node:test";
import { MockLanguageModelV4 } from "ai/test";
import { textReserve } from "../lib/free-config.js";
import type { ModelFactory } from "../lib/models.js";
import { handleTeach } from "../lib/teach.js";
import { captureLogs, deps, freeAndHandStore, FIXED_NOW, HAND_TOKEN, liveEnv, makePng, post, reply, TEST_MONTH } from "./helpers.js";

// Teach mode (/api/teach) under a free code: every model call it makes is reserved before, capped, and counted after (docs/free-launch-plan.md).

let logs: ReturnType<typeof captureLogs>;
beforeEach(() => {
  logs = captureLogs();
});
afterEach(() => logs.restore());

const env = (extra: Record<string, string | undefined> = {}) => liveEnv({ FREE_CODE_IP_SALT: "a-long-random-test-salt-0123456789abcdef", TEACH_SEAL_KEY: randomBytes(32).toString("hex"), ...extra });

const COURSE = "bc-math-9";
const STATEMENT = "2x + 3 = 11";
const STEPS = ["2x = 11 - 3", "2x = 8", "x = 4"];
const j = (value: unknown) => JSON.stringify(value);
const LESSON = {
  is_math: true,
  fits_course: true,
  title: "Two-step equations",
  steps: ["Undo the adding first.", "Then undo the multiplying."],
  example: { prompt_plain: "3x + 2 = 14", steps: ["3x = 12", "x = 4"], final_answer: "x = 4" },
  spoken: "Two undoing moves, one at a time.",
};
const PRACTICE = { prompt_plain: STATEMENT, steps: STEPS, final_answer: "x = 4" };
const OWN_SOLUTION = { steps: ["Subtract 3 from both sides: 2x = 8", "Divide both sides by 2: x = 4"], final_answer: "x = 4" };
const AGREE = j({ equivalent: true, single_answer: true, first_wrong_step: null });
const SOLVED = j({ final_answer: "x = 4" });
const FOLLOWUP = j({ answer_text: "Because it undoes the order." });
const DIAGNOSIS = j({ earlier_lines: ["2x = 8"], flagged_line_as_read: "x = 5", slip_found: true, tags: [2], replacement: "x = 4", explanation: "The last number slipped.", });
const CHECK_OK = j({ strike_covers_the_slip: true, edited_line_is_right: true });
const NO_SLIP = j({ earlier_lines: ["2x = 8"], flagged_line_as_read: "x = 4", slip_found: false, tags: [], replacement: "", explanation: "" });

// One call of the fake model: 100 input and 50 output tokens at gpt-6.1-sol's price (US$2 and US$10 per million) = 700 millionths.
const PER_CALL = 700;
// The most one call can cost for a free code: two attempts of (25,000 input tokens + the 3,000 output cap).
const RESERVE = textReserve("gpt-6.1-sol", FIXED_NOW, 3000)!.total;
const STT_2_SECONDS = 150;

type Answers = Partial<Record<"explain" | "followup" | "practice" | "solve" | "solver" | "comparer" | "diagnose" | "check", string | (() => never)>>;
function fake(answers: Answers) {
  const calls: { role: string; maxOutputTokens: number | undefined }[] = [];
  const language = new MockLanguageModelV4({
    doGenerate: async (options) => {
      const system = options.prompt.filter((m) => m.role === "system").map((m) => String(m.content)).join("\n");
      const role =
        system.includes("You are a careful mathematician") ? "solver"
        : system.includes("You check a worked solution") ? "comparer"
        : system.includes("You write one practice problem") ? "practice"
        : system.includes("You write the full worked solution") ? "solve"
        : system.includes("answering a follow-up question") ? "followup"
        : system.includes("asked to learn a concept") ? "explain"
        : system.includes("You check one proposed edit") ? "check"
        : "diagnose";
      calls.push({ role, maxOutputTokens: options.maxOutputTokens });
      const answer = answers[role as keyof Answers];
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
    transcription: () => ({
      specificationVersion: "v4",
      provider: "fake",
      modelId: "fake-stt",
      doGenerate: async () => ({ text: "why does it work", segments: [], language: "en", durationInSeconds: 2, warnings: [], response: { timestamp: new Date(), modelId: "fake-stt" } }),
    }),
    speech: () => {
      throw new Error("no speech model expected");
    },
  };
  return { models, calls };
}

const common = { session_id: "s1", course: COURSE };
const explainBody = { action: "explain", ...common, concept: "two-step equations" };
const followupBody = (extra: Record<string, unknown> = {}) => ({ action: "followup", ...common, concept: "two-step equations", lesson_text: "Undo the adding first.", recent: [], question: "why?", ...extra });
const practiceBody = (extra: Record<string, unknown> = {}) => ({ action: "practice", ...common, concept: "two-step equations", lesson_text: "Undo the adding first.", example: LESSON.example, ...extra });
const solveBody = (extra: Record<string, unknown> = {}) => ({ action: "solve", ...common, problem_id: `own:${COURSE}`, problem_text: STATEMENT, ...extra });
const correctBody = { action: "correct", ...common, problem_id: "u3-04", drawing_revision: 9, image_png_base64: makePng(800, 600), flagged_line: 2, tags: [1, 2, 3].map((id) => ({ id, x: 40 * id, y: 200, w: 30, h: 30 })) };
const audio = (bytes = 8) => Buffer.alloc(bytes, 1).toString("base64");

function setup(answers: Answers, extra: Record<string, string | undefined> = {}) {
  const { store } = freeAndHandStore();
  const f = fake(answers);
  const d = deps(env(extra), f.models, { store });
  const free = (body: unknown) => handleTeach(post("/api/teach", body), d);
  const hand = (body: unknown) => handleTeach(post("/api/teach", body, HAND_TOKEN), d);
  return { store, free, hand, ...f };
}
const spent = (store: ReturnType<typeof freeAndHandStore>["store"]) => store.freeMonth(TEST_MONTH).micros;

describe("a free code's teach calls are reserved, capped and counted", () => {
  it("explain: reserves one call, gives the model the 3,000-token cap, settles to the call's estimate and logs both", async () => {
    const { store, free, calls } = setup({ explain: j(LESSON) });
    const r = await reply(await free(explainBody));
    assert.equal(r.status, 200);
    assert.equal(spent(store), PER_CALL);
    assert.deepEqual(calls.map((c) => c.maxOutputTokens), [3000]);
    const line = logs.lines.at(-1)!;
    assert.deepEqual([line.free_teach_explain_reserved_usd, line.free_teach_explain_counted_usd, line.free_teach_explain_basis], [RESERVE / 1e6, PER_CALL / 1e6, "estimated"]);
  });

  it("a hand-made code is not reserved, not counted and not capped on any teach action", async () => {
    const { store, hand, calls } = setup({ explain: j(LESSON), followup: FOLLOWUP, practice: j(PRACTICE), solve: j(OWN_SOLUTION), solver: SOLVED, comparer: AGREE, diagnose: DIAGNOSIS, check: CHECK_OK });
    for (const body of [explainBody, followupBody(), practiceBody(), solveBody(), correctBody]) assert.equal((await hand(body)).status, 200, String((body as { action: string }).action));
    assert.equal(spent(store), 0);
    assert.ok(calls.length >= 12 && calls.every((c) => c.maxOutputTokens === undefined), "no cap was sent");
  });

  it("practice with an example: five calls (the problem, then the solver and comparer for the example and for the problem)", async () => {
    const { store, free, calls } = setup({ practice: j(PRACTICE), solver: SOLVED, comparer: AGREE });
    const r = await reply(await free(practiceBody()));
    assert.deepEqual([r.status, r.json.reason], [200, null]);
    assert.equal(calls.length, 5);
    assert.ok(calls.every((c) => c.maxOutputTokens === 3000));
    assert.equal(spent(store), 5 * PER_CALL);
  });

  it("practice with no example: three calls", async () => {
    const { store, free, calls } = setup({ practice: j(PRACTICE), solver: SOLVED, comparer: AGREE });
    assert.equal((await free(practiceBody({ example: undefined }))).status, 200);
    assert.equal(calls.length, 3);
    assert.equal(spent(store), 3 * PER_CALL);
  });

  it("practice: a problem that cannot be written counts only the writing; the checks that never ran give their share back", async () => {
    const { store, free, calls } = setup({ practice: j({ prompt_plain: "", steps: [], final_answer: "" }), solver: SOLVED, comparer: AGREE });
    const r = await reply(await free(practiceBody({ example: undefined })));
    assert.deepEqual([r.status, r.json.reason], [200, "not_checked"]);
    assert.deepEqual(calls.map((c) => c.role), ["practice"]);
    assert.equal(spent(store), PER_CALL);
  });

  it("followup: typed is one call; spoken adds the speech-to-text by the provider's duration", async () => {
    const typed = setup({ followup: FOLLOWUP });
    assert.equal((await typed.free(followupBody())).status, 200);
    assert.equal(spent(typed.store), PER_CALL);

    const spoken = setup({ followup: FOLLOWUP });
    const r = await reply(await spoken.free(followupBody({ question: undefined, audio_base64: audio() })));
    assert.deepEqual([r.status, r.json.transcript], [200, "why does it work"]);
    assert.equal(spent(spoken.store), STT_2_SECONDS + PER_CALL);
    assert.equal(logs.lines.at(-1)!.free_teach_followup_basis, "estimated");
  });

  it("followup: a free code's recording may be at most 300 KB; a hand-made code's limit is still 2.5 MB", async () => {
    const { store, free, hand } = setup({ followup: FOLLOWUP });
    const r = await reply(await free(followupBody({ question: undefined, audio_base64: audio(300_001) })));
    assert.deepEqual([r.status, r.json.reason], [422, "audio_over_300_KB_for_free_code"]);
    assert.equal(spent(store), 0);
    assert.equal((await free(followupBody({ question: undefined, audio_base64: audio(300_000) }))).status, 200);
    assert.equal((await hand(followupBody({ question: undefined, audio_base64: audio(300_001) }))).status, 200);
  });

  it("solve: a stored (bank) problem makes no call and costs nothing; an own problem is three calls", async () => {
    const { store, free, calls } = setup({ solve: j(OWN_SOLUTION), solver: SOLVED, comparer: AGREE });
    const bank = await reply(await free(solveBody({ problem_id: "la-02", course: "linear-algebra", problem_text: undefined })));
    assert.equal(bank.status, 200);
    assert.deepEqual([calls.length, spent(store)], [0, 0]);
    const own = await reply(await free(solveBody()));
    assert.deepEqual([own.status, own.json.reason], [200, null]);
    assert.equal(calls.length, 3);
    assert.equal(spent(store), 3 * PER_CALL);
  });

  it("solve: when the comparer fails the writing and the solver are counted at their estimate and the comparer keeps its whole reserve", async () => {
    const { store, free } = setup({ solve: j(OWN_SOLUTION), solver: SOLVED, comparer: () => { throw new Error("provider down"); } });
    const r = await reply(await free(solveBody()));
    assert.equal(r.status, 502);
    assert.equal(spent(store), 2 * PER_CALL + RESERVE);
  });

  it("correct: two calls when a slip is found, one when none is (the check never runs and its share comes back)", async () => {
    const found = setup({ diagnose: DIAGNOSIS, check: CHECK_OK });
    const r = await reply(await found.free(correctBody));
    assert.deepEqual([r.status, r.json.reason], [200, null]);
    assert.deepEqual(found.calls.map((c) => c.role), ["diagnose", "check"]);
    assert.ok(found.calls.every((c) => c.maxOutputTokens === 3000));
    assert.equal(spent(found.store), 2 * PER_CALL);

    const none = setup({ diagnose: NO_SLIP, check: CHECK_OK });
    assert.equal((await reply(await none.free(correctBody))).json.reason, "no_slip_found");
    assert.deepEqual(none.calls.map((c) => c.role), ["diagnose"]);
    assert.equal(spent(none.store), PER_CALL);
  });

  it("a failed call keeps its whole reserve counted (it may have been billed)", async () => {
    const { store, free } = setup({ explain: () => { throw new Error("provider down"); } });
    assert.equal((await free(explainBody)).status, 502);
    assert.equal(spent(store), RESERVE);
    assert.match(String(logs.lines.at(-1)!.free_teach_explain_basis), /^reserve_kept_failed/);
  });
});

describe("a free code is refused teach calls that would pass the ceiling", () => {
  it("refuses 403 free_tutoring_full before any model is called when the whole action's worst case does not fit", async () => {
    const { store, free, calls } = setup({ practice: j(PRACTICE), solver: SOLVED, comparer: AGREE, explain: j(LESSON) });
    // Room for one call's reserve but not for practice's five.
    store.setFreeSpend(TEST_MONTH, 50_000_000 - 2 * RESERVE);
    const refused = await reply(await free(practiceBody()));
    assert.deepEqual([refused.status, refused.json.error], [403, "free_tutoring_full"]);
    assert.equal(calls.length, 0);
    assert.equal(spent(store), 50_000_000 - 2 * RESERVE, "nothing was counted");
    assert.equal((await free(explainBody)).status, 200, "an action that fits is still answered");
  });

  it("a free code at the ceiling is refused at the gate on every teach action, with no model called", async () => {
    const { store, free, calls } = setup({ explain: j(LESSON) });
    store.setFreeSpend(TEST_MONTH, 50_000_000);
    for (const body of [explainBody, followupBody(), practiceBody(), solveBody(), correctBody]) {
      const r = await reply(await free(body));
      assert.deepEqual([r.status, r.json.error], [403, "free_tutoring_full"], String((body as { action: string }).action));
    }
    assert.equal(calls.length, 0);
  });
});
