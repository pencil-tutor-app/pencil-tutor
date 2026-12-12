import assert from "node:assert/strict";
import { afterEach, beforeEach, describe, it } from "node:test";
import { randomBytes } from "node:crypto";
import { handleAsk } from "../lib/ask.js";
import { handleConsult, SCRIPTED_CONSULT_ANSWER } from "../lib/consult.js";
import { AFTER_ATTEMPT_NOTE, PRE_ATTEMPT_NOTE, TUTOR_WROTE_HEADING } from "../lib/policy.js";
import { sealKeyFor, sealReference } from "../lib/seal.js";
import { ANSWER_WITHHELD_TEXT } from "../lib/spoken.js";
import { askBody, captureLogs, deps, FIXED_NOW, fakeModels, liveEnv, makePng, post, reply, TOKEN } from "./helpers.js";

let logs: ReturnType<typeof captureLogs>;
beforeEach(() => {
  logs = captureLogs();
});
afterEach(() => logs.restore());

const SCRIPTED = { APP_ACCESS_TOKEN: TOKEN, TUTOR_SCRIPTED: "1" };
const consultBody = (overrides: Record<string, unknown> = {}) => ({
  session_id: "s1",
  problem_id: "u3-04",
  drawing_revision: 4,
  image_png_base64: makePng(800, 600),
  question: "can you check my second line",
  recent: [{ role: "tutor", text: "Hi, I'm here." }],
  ...overrides,
});

describe("consult auth and validation", () => {
  it("answers 401 without the token, 405 for an authenticated GET, 503 without the key", async () => {
    assert.equal((await handleConsult(post("/api/consult", consultBody(), null), deps(SCRIPTED))).status, 401);
    const get = new Request("https://example.test/api/consult", { headers: { authorization: `Bearer ${TOKEN}` } });
    assert.equal((await handleConsult(get, deps(SCRIPTED))).status, 405);
    const r = await reply(await handleConsult(post("/api/consult", {}), deps({ APP_ACCESS_TOKEN: TOKEN })));
    assert.deepEqual([r.status, r.json.error, r.json.reason], [503, "missing_key", "OPENAI_API_KEY is not set"]);
  });

  it("rejects a blank question, a too-long question, too many turns and a bad role with 422", async () => {
    const d = () => deps(SCRIPTED);
    const bad: Record<string, unknown>[] = [
      { question: "   " },
      { question: "q".repeat(801) },
      { recent: Array.from({ length: 9 }, () => ({ role: "student", text: "hi" })) },
      { recent: [{ role: "robot", text: "hi" }] },
      { recent: [{ role: "student", text: "t".repeat(401) }] },
    ];
    for (const overrides of bad) {
      const r = await reply(await handleConsult(post("/api/consult", consultBody(overrides)), d()));
      assert.equal(r.status, 422, JSON.stringify(overrides).slice(0, 40));
      assert.equal(r.json.error, "invalid_request");
    }
  });

  it("rejects an oversize image and an unknown problem with 422", async () => {
    const d = () => deps(SCRIPTED);
    const big = await reply(await handleConsult(post("/api/consult", consultBody({ image_png_base64: makePng(800, 600, 410_000) })), d()));
    assert.deepEqual([big.status, big.json.error], [422, "invalid_image"]);
    const unknown = await reply(await handleConsult(post("/api/consult", consultBody({ problem_id: "nope" })), d()));
    assert.deepEqual([unknown.status, unknown.json.error], [422, "unknown_problem"]);
  });
});

describe("consult answers", () => {
  it("scripted mode answers from the script with no key and no network", async () => {
    const r = await reply(await handleConsult(post("/api/consult", consultBody()), deps(SCRIPTED)));
    assert.deepEqual([r.status, r.json.answer_text, r.json.model, r.json.drawing_revision], [200, SCRIPTED_CONSULT_ANSWER, "scripted", 4]);
  });

  it("asks the ask model with the consult policy, the question, the earlier turns and the page, and returns its words", async () => {
    const { models, prompts } = fakeModels("Line one is 2x + 3 = 11. Line two looks unfinished. What did you do to both sides?");
    const r = await reply(await handleConsult(post("/api/consult", consultBody()), deps(liveEnv(), models)));
    assert.equal(r.status, 200);
    assert.equal(r.json.answer_text, "Line one is 2x + 3 = 11. Line two looks unfinished. What did you do to both sides?");
    assert.equal(r.json.model, "gpt-6-luna");
    assert.equal(prompts.length, 1);
    const sent = prompts[0]!;
    assert.match(sent, /page reader behind a voice math tutor/);
    assert.match(sent, /can you check my second line/);
    assert.match(sent, /tutor: Hi, I'm here\./);
    assert.match(sent, /Reference worked solution/);
    assert.match(sent, /image\/png/);
  });

  it("answers 502 with a label (no provider message) when the model fails", async () => {
    const { models } = fakeModels(() => {
      throw new Error("boom [REDACTED:openai_token]");
    });
    const r = await reply(await handleConsult(post("/api/consult", consultBody()), deps(liveEnv(), models)));
    assert.deepEqual([r.status, r.json.error], [502, "model_error"]);
    assert.ok(!JSON.stringify(r.json).includes("sk-secret"));
    assert.ok(!logs.raw.join("\n").includes("sk-secret"));
  });

  it("falls back to a plain 'try again' line when the model says nothing", async () => {
    const { models } = fakeModels("   ");
    const r = await reply(await handleConsult(post("/api/consult", consultBody()), deps(liveEnv(), models)));
    assert.equal(r.status, 200);
    assert.match(String(r.json.answer_text), /try again/);
    assert.equal(logs.lines.at(-1)?.reason, "empty_answer");
  });
});

describe("consult: show me how", () => {
  const ask = (answer: string, overrides: Record<string, unknown> = {}) => {
    const { models, prompts } = fakeModels(answer);
    return handleConsult(post("/api/consult", consultBody({ question: "I have no idea, show me", ...overrides })), deps(liveEnv(), models)).then(async (res) => ({ ...(await reply(res)), prompts }));
  };

  it("maps an answer that is SHOW_ME after trimming to show_me true and an empty answer, and logs the event with labels only", async () => {
    for (const answer of ["SHOW_ME", "  SHOW_ME\n"]) {
      logs.lines.length = 0;
      const r = await ask(answer, { show_me_ok: true });
      assert.deepEqual([r.status, r.json.show_me, r.json.answer_text, r.json.model, r.json.drawing_revision], [200, true, "", "gpt-6-luna", 4]);
      assert.equal(logs.lines.filter((l) => l.event === "consult_show_me").length, 1);
      assert.deepEqual([logs.lines.at(-1)?.reason, logs.lines.at(-1)?.show_me], ["show_me", true]);
    }
    const text = logs.raw.join("\n");
    for (const secret of ["no idea", "SHOW_ME"]) assert.ok(!text.includes(secret), `log must not contain ${secret}`);
  });

  it("the SHOW_ME rule is in the system prompt only when the request says show_me_ok", async () => {
    const withIt = await ask("Line one is written.", { show_me_ok: true });
    const without = await ask("Line one is written.");
    const falsy = await ask("Line one is written.", { show_me_ok: false });
    assert.match(withIt.prompts[0]!, /answer with exactly SHOW_ME/);
    for (const r of [without, falsy]) assert.doesNotMatch(r.prompts[0]!, /SHOW_ME/);
  });

  it("an older app (no show_me_ok) never gets an empty answer: a model that says SHOW_ME anyway is passed through as words", async () => {
    const r = await ask("SHOW_ME");
    assert.deepEqual([r.status, r.json.answer_text, "show_me" in r.json], [200, "SHOW_ME", false]);
  });

  it("any other answer goes through as before, with no show_me field, even when the app can show", async () => {
    for (const answer of ["Line two has a sign slip.", "SHOW_ME is what I would say, but first look at line two.", "show_me"]) {
      const r = await ask(answer, { show_me_ok: true });
      assert.deepEqual([r.status, r.json.answer_text, "show_me" in r.json], [200, answer, false], answer);
    }
  });

  it("a bad show_me_ok is a 422", async () => {
    const r = await ask("x", { show_me_ok: "yes" });
    assert.deepEqual([r.status, r.json.error], [422, "invalid_request"]);
  });
});

describe("consult logging", () => {
  it("writes one line with sizes and counts, never the student's words, the answer, the token or the key", async () => {
    const { models } = fakeModels("SECRET-ANSWER about the minus sign");
    await handleConsult(post("/api/consult", consultBody({ question: "SECRET-QUESTION about line two" })), deps(liveEnv(), models));
    await handleConsult(post("/api/consult", consultBody(), "wrong-token"), deps(liveEnv(), models));
    assert.equal(logs.lines.length, 2, "exactly one line per request");
    const ok = logs.lines[0]!;
    for (const key of ["request_id", "endpoint", "provider", "model", "latency_ms", "image_bytes", "question_chars", "recent_turns", "answer_chars", "outcome", "status"]) {
      assert.ok(key in ok, `log line has ${key}`);
    }
    assert.equal(ok.endpoint, "consult");
    assert.equal(ok.question_chars, "SECRET-QUESTION about line two".length);
    const all = logs.raw.join("\n");
    for (const secret of ["SECRET-ANSWER", "SECRET-QUESTION", "minus sign", TOKEN, "sk-test-not-real", "wrong-token"]) {
      assert.ok(!all.includes(secret), `log must not contain ${secret}`);
    }
  });
});

// ---------------------------------------------------------------- tutor_wrote and SHOW_ME_NEXT (docs/tutor-ink-plan.md)

const TUTOR_WROTE = [
  { n: 1, kind: "step", text: "TUTORTEXT-ONE 2x = 11 - 3" },
  { n: 2, kind: "step", text: "TUTORTEXT-TWO 2x = 8" },
  { n: 3, kind: "correction", text: "TUTORTEXT-THREE x = 4" },
];
const tutorWroteChars = TUTOR_WROTE.reduce((sum, l) => sum + l.text.length, 0);
const TEACH_ENV = () => liveEnv({ TEACH_SEAL_KEY: randomBytes(32).toString("hex") });
const PRACTICE = "2x + 3 = 11";
// A practice problem (sealed reference) so the pre-attempt note and the answer guard are in play. The key must be the env's own.
const practiceRef = (env: Record<string, string | undefined>) =>
  ({ problem_id: "own:bc-math-9", problem_text: PRACTICE, problem_ref: sealReference(sealKeyFor(env)!, { course: "bc-math-9", worked_solution: ["2x = 8", "x = 4"], final_answer: "x = 4" }, PRACTICE, FIXED_NOW) });

describe("consult: tutor_wrote", () => {
  const ask = (answer: string, overrides: Record<string, unknown> = {}, env: Record<string, string | undefined> = liveEnv()) => {
    const { models, prompts } = fakeModels(answer);
    return handleConsult(post("/api/consult", consultBody(overrides)), deps(env, models)).then(async (res) => ({ ...(await reply(res)), prompts }));
  };

  it("adds the block after the reference block and before the conversation, one line per tutor line, and sends nothing without it", async () => {
    const r = await ask("Line two is your own work.", { tutor_wrote: TUTOR_WROTE });
    assert.equal(r.status, 200);
    const sent = r.prompts[0]!;
    assert.ok(sent.includes(TUTOR_WROTE_HEADING));
    for (const l of TUTOR_WROTE) assert.ok(sent.includes(`- tutor line ${l.n} (${l.kind}): ${l.text}`), String(l.n));
    assert.ok(sent.indexOf("Reference worked solution") < sent.indexOf(TUTOR_WROTE_HEADING));
    assert.ok(sent.indexOf(TUTOR_WROTE_HEADING) < sent.indexOf("The conversation so far"));
    for (const none of [undefined, []]) {
      const plain = await ask("ok", none === undefined ? {} : { tutor_wrote: none });
      assert.ok(!plain.prompts[0]!.includes("teal ink"), "no block when the tutor wrote nothing");
    }
  });

  it("logs only the counts, never a tutor line", async () => {
    await ask("ok", { tutor_wrote: TUTOR_WROTE });
    const entry = logs.lines.at(-1)!;
    assert.deepEqual([entry.tutor_wrote_lines, entry.tutor_wrote_chars], [3, tutorWroteChars]);
    assert.ok(!logs.raw.join("\n").includes("TUTORTEXT"));
    logs.lines.length = 0;
    await ask("ok", {});
    assert.ok(!("tutor_wrote_lines" in logs.lines.at(-1)!));
  });

  it("a practice problem: with tutor lines on the page the pre-attempt note is off and the answer is not withheld; without them both stay on", async () => {
    const env = TEACH_ENV();
    const shown = await ask("Following your second line, x equals four.", { ...practiceRef(env), tutor_wrote: TUTOR_WROTE, attempted: false }, env);
    assert.equal(shown.json.answer_text, "Following your second line, x equals four.");
    assert.ok(!shown.prompts[0]!.includes(PRE_ATTEMPT_NOTE) && !shown.prompts[0]!.includes(AFTER_ATTEMPT_NOTE));
    assert.deepEqual([logs.lines.at(-1)!.reason, logs.lines.at(-1)!.answer_guard, logs.lines.at(-1)!.answer_withheld], ["answered", "skipped_tutor_wrote", undefined]);

    const hidden = await ask("Sure, x equals four.", { ...practiceRef(env), attempted: false }, env);
    assert.equal(hidden.json.answer_text, ANSWER_WITHHELD_TEXT);
    assert.ok(hidden.prompts[0]!.includes(PRE_ATTEMPT_NOTE));
    const empty = await ask("Sure, x equals four.", { ...practiceRef(env), tutor_wrote: [] }, env);
    assert.equal(empty.json.answer_text, ANSWER_WITHHELD_TEXT, "an empty list does not turn the guard off");
  });

  it("is limited: at most 24 lines, n 1 to 99, a known kind, text at most 200", async () => {
    const line = { n: 1, kind: "step", text: "x" };
    const bad: Record<string, unknown>[] = [
      { tutor_wrote: Array.from({ length: 25 }, (_, i) => ({ ...line, n: i + 1 })) },
      { tutor_wrote: [{ ...line, n: 0 }] },
      { tutor_wrote: [{ ...line, n: 100 }] },
      { tutor_wrote: [{ ...line, n: 1.5 }] },
      { tutor_wrote: [{ ...line, kind: "hint" }] },
      { tutor_wrote: [{ ...line, text: "t".repeat(201) }] },
      { tutor_wrote: "x" },
    ];
    for (const overrides of bad) {
      const r = await ask("x", overrides);
      assert.deepEqual([r.status, r.json.error], [422, "invalid_request"], JSON.stringify(overrides).slice(0, 50));
    }
    const full = await ask("ok", { tutor_wrote: Array.from({ length: 24 }, (_, i) => ({ n: i + 1, kind: "answer", text: "t".repeat(200) })) });
    assert.equal(full.status, 200);
    assert.deepEqual([logs.lines.at(-1)!.tutor_wrote_lines, logs.lines.at(-1)!.tutor_wrote_chars], [24, 4800]);
  });
});

describe("consult: SHOW_ME_NEXT", () => {
  const ask = (answer: string, overrides: Record<string, unknown> = {}) => {
    const { models, prompts } = fakeModels(answer);
    return handleConsult(post("/api/consult", consultBody({ question: "okay next", ...overrides })), deps(liveEnv(), models)).then(async (res) => ({ ...(await reply(res)), prompts }));
  };
  const ready = { show_me_ok: true, tutor_wrote: TUTOR_WROTE };

  it("maps an answer that is exactly SHOW_ME_NEXT after trimming to show_me_next true and an empty answer, and logs the event with no words", async () => {
    for (const answer of ["SHOW_ME_NEXT", "  SHOW_ME_NEXT\n"]) {
      logs.lines.length = 0;
      const r = await ask(answer, ready);
      assert.deepEqual([r.status, r.json.show_me_next, r.json.answer_text, r.json.model, r.json.drawing_revision, "show_me" in r.json], [200, true, "", "gpt-6-luna", 4, false]);
      assert.equal(logs.lines.filter((l) => l.event === "consult_show_me_next").length, 1);
      assert.deepEqual([logs.lines.at(-1)?.reason, logs.lines.at(-1)?.show_me_next], ["show_me_next", true]);
    }
    const text = logs.raw.join("\n");
    for (const secret of ["okay next", "TUTORTEXT"]) assert.ok(!text.includes(secret), `log must not contain ${secret}`);
  });

  it("the rule is in the system prompt only with show_me_ok AND written tutor lines", async () => {
    const both = await ask("Line two.", ready);
    assert.match(both.prompts[0]!, /answer with exactly SHOW_ME_NEXT/);
    assert.match(both.prompts[0]!, /answer with exactly SHOW_ME and nothing else/, "the SHOW_ME rule stays");
    for (const overrides of [{ show_me_ok: true }, { show_me_ok: true, tutor_wrote: [] }, { tutor_wrote: TUTOR_WROTE }, { show_me_ok: false, tutor_wrote: TUTOR_WROTE }, {}]) {
      const r = await ask("Line two.", overrides);
      assert.doesNotMatch(r.prompts[0]!, /SHOW_ME_NEXT/, JSON.stringify(overrides).slice(0, 40));
    }
  });

  it("a SHOW_ME_NEXT answer is passed through as words when the request cannot take it: no show_me_ok, or no tutor lines", async () => {
    for (const overrides of [{ tutor_wrote: TUTOR_WROTE }, { show_me_ok: true }, { show_me_ok: true, tutor_wrote: [] }, { show_me_ok: false, tutor_wrote: TUTOR_WROTE }]) {
      const r = await ask("SHOW_ME_NEXT", overrides);
      assert.deepEqual([r.status, r.json.answer_text, "show_me_next" in r.json], [200, "SHOW_ME_NEXT", false], JSON.stringify(overrides).slice(0, 40));
    }
  });

  it("SHOW_ME still works beside it (with and without tutor lines) and wins when the model says it", async () => {
    for (const overrides of [{ show_me_ok: true }, ready]) {
      const r = await ask("SHOW_ME", { question: "I have no idea, show me", ...overrides });
      assert.deepEqual([r.status, r.json.show_me, r.json.answer_text, "show_me_next" in r.json], [200, true, "", false]);
    }
  });

  it("any other answer keeps going as words, with neither field, even when the app can show", async () => {
    for (const answer of ["Line two has a sign slip.", "SHOW_ME_NEXT is what I would say, but look first.", "show_me_next", "SHOW_ME_NEXT please"]) {
      const r = await ask(answer, ready);
      assert.deepEqual([r.status, r.json.answer_text, "show_me_next" in r.json, "show_me" in r.json], [200, answer, false, false], answer);
    }
  });
});

describe("ask: tutor_wrote", () => {
  const ask = (answer: string, overrides: Record<string, unknown> = {}, env: Record<string, string | undefined> = liveEnv()) => {
    const { models, prompts } = fakeModels(answer);
    return handleAsk(post("/api/ask", askBody(overrides)), deps(env, models)).then(async (res) => ({ ...(await reply(res)), prompts }));
  };

  it("adds the same block after the reference block, logs only counts, and sends nothing without it", async () => {
    const r = await ask("Look at your second line.", { tutor_wrote: TUTOR_WROTE });
    assert.equal(r.status, 200);
    const sent = r.prompts[0]!;
    assert.ok(sent.includes(TUTOR_WROTE_HEADING));
    for (const l of TUTOR_WROTE) assert.ok(sent.includes(`- tutor line ${l.n} (${l.kind}): ${l.text}`), String(l.n));
    assert.ok(sent.indexOf("Reference worked solution") < sent.indexOf(TUTOR_WROTE_HEADING));
    const entry = logs.lines.at(-1)!;
    assert.deepEqual([entry.tutor_wrote_lines, entry.tutor_wrote_chars], [3, tutorWroteChars]);
    assert.ok(!logs.raw.join("\n").includes("TUTORTEXT"));
    assert.ok(!(await ask("ok")).prompts[0]!.includes("teal ink"));
  });

  it("a practice problem: with tutor lines the pre-attempt note is off and the answer is not withheld; without them both stay on", async () => {
    const env = TEACH_ENV();
    const shown = await ask("Following your second line, x equals four.", { ...practiceRef(env), tutor_wrote: TUTOR_WROTE }, env);
    assert.equal(shown.json.answer_text, "Following your second line, x equals four.");
    assert.ok(!shown.prompts[0]!.includes(PRE_ATTEMPT_NOTE));
    assert.deepEqual([logs.lines.at(-1)!.reason, logs.lines.at(-1)!.answer_guard], ["answered", "skipped_tutor_wrote"]);
    const hidden = await ask("Sure, x equals four.", practiceRef(env), env);
    assert.equal(hidden.json.answer_text, ANSWER_WITHHELD_TEXT);
    assert.ok(hidden.prompts[0]!.includes(PRE_ATTEMPT_NOTE));
  });

  it("is limited like consult: 25 lines is 422", async () => {
    const r = await ask("x", { tutor_wrote: Array.from({ length: 25 }, (_, i) => ({ n: i + 1, kind: "step", text: "x" })) });
    assert.deepEqual([r.status, r.json.error], [422, "invalid_request"]);
  });
});
