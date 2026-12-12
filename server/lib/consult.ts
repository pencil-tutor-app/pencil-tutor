import { z } from "zod";
import { maxOutputTokensOf, textReserve } from "./free-config.js";
import { countModelResult, paidCall, refuse } from "./free-spend.js";
import { configForLevel, defaultDeps, gate, issueReason, meterActivity, type Deps } from "./gate.js";
import { RequestCtx, readJson } from "./http.js";
import { logLine } from "./log.js";
import { checkImage } from "./image.js";
import { runAskModel } from "./models.js";
import { buildConsultPrompt, consultSystem, MAX_TURNS, SHOW_ME_MARKER, SHOW_ME_NEXT_MARKER, tutorWroteFields, TurnSchema, TutorWroteSchema } from "./policy.js";
import { levelOf, problemFields } from "./problems.js";
import { afterQuestion } from "./record/runtime.js";
import { guardSpokenAnswer } from "./spoken.js";
import { resolveRequestProblem } from "./teach-ref.js";
import { usageFields } from "./usage.js";

export const SCRIPTED_CONSULT_ANSWER = "This is a scripted page report. Line one is written and the latest line looks unfinished. Ask what they did to both sides.";
const NO_ANSWER_TEXT = "I couldn't read the page just now. Ask the student to try again in a moment.";

const ConsultRequestSchema = z.object({
  session_id: z.string().max(100).optional(),
  problem_id: z.string().max(40),
  // The typed statement of an own problem ("own:<course>"); required then, ignored for a bank id (problems.ts resolveProblem).
  problem_text: z.string().optional(),
  // The sealed reference of a teach practice problem (lib/seal.ts); with it the problem has its checked solution and answer.
  problem_ref: z.string().max(6000).optional(),
  // Whether the student has finished a line of their own work on a practice problem. Missing counts as false.
  attempted: z.boolean().optional(),
  // True only from an app that can open the Show me how panel. Without it the answer is always words, as before (decision 7 of the plan).
  show_me_ok: z.boolean().optional(),
  // Every tutor line currently written on the page in the tutor's own ink (numbered stably). With it the tutor chose to show its work: the
  // prompt names those lines, the practice pre-attempt note and the answer guard are off, and with show_me_ok "next" can answer SHOW_ME_NEXT.
  tutor_wrote: TutorWroteSchema.optional(),
  drawing_revision: z.number().int().nonnegative().optional(),
  image_png_base64: z.string().min(1),
  // What the student just said, from the Live session's own transcript (no audio crosses this endpoint).
  question: z.string().max(800).refine((q) => q.trim().length > 0, "question must not be blank"),
  recent: z.array(TurnSchema).max(MAX_TURNS).default([]),
});

// POST /api/consult: the page reader GPT-Live delegates to. GPT-Live cannot take images, so the iPad sends the page
// picture here over HTTPS when a delegation fires. Same gate, image rules, ask model and failure labels as /api/ask.
export async function handleConsult(request: Request, deps: Deps = defaultDeps()): Promise<Response> {
  const ctx = new RequestCtx("consult", request.method);

  const opened = await gate(ctx, request, deps, ["ask"]);
  if (!opened.ok) return opened.response;

  const body = await readJson(request);
  if (!body.ok) return ctx.fail(body.status, body.error, body.reason);

  const parsed = ConsultRequestSchema.safeParse(body.value);
  if (!parsed.success) return ctx.fail(422, "invalid_request", issueReason(parsed.error), "invalid_request");
  const req = parsed.data;

  const image = checkImage(req.image_png_base64);
  if (!image.ok) {
    ctx.note({ image_bytes: image.bytes });
    return ctx.fail(422, "invalid_image", image.reason, `invalid_image:${image.reason}`);
  }
  // Sizes and counts only. The student's words and the answer are never logged.
  ctx.note({ image_bytes: image.image.bytes, question_chars: req.question.length, recent_turns: req.recent.length });
  const tutorWrote = req.tutor_wrote ?? [];
  const showsTutorWork = tutorWrote.length > 0;
  if (req.tutor_wrote) ctx.note(tutorWroteFields(tutorWrote));

  const resolved = resolveRequestProblem(ctx, deps.env, deps.now?.() ?? new Date(), req);
  if (!resolved.ok) return ctx.fail(resolved.status, resolved.error, resolved.reason, resolved.error);
  const problem = resolved.problem;
  ctx.note(problemFields(problem));

  // A valid question to the page reader is student activity.
  await meterActivity(ctx, opened, "question");
  await afterQuestion(ctx, deps, opened, { sessionId: req.session_id, problemId: problem.id });

  const echo = req.drawing_revision === undefined ? {} : { drawing_revision: req.drawing_revision };
  const done = (answer: string, model: string, label: string) => {
    ctx.note({ answer_chars: answer.length });
    return ctx.respond(200, { answer_text: answer, ...echo, model, latency_ms: Date.now() - ctx.startedAt }, "ok", label);
  };

  if (opened.scripted) return done(SCRIPTED_CONSULT_ANSWER, "scripted", "scripted_answer");

  const picked = configForLevel(ctx, opened, deps.env, "ask", levelOf(problem));
  if (!picked.ok) return picked.response;
  const cfg = picked.cfg;
  if (cfg.effort) ctx.note({ effort: cfg.effort });
  // For a free code the call is bounded (an output-token cap) and metered (reserve before, settle after): lib/free-spend.ts.
  const cap = maxOutputTokensOf(deps.env);
  const paid = await paidCall(ctx, deps.env, opened, {
    kind: "consult",
    reserve: () => textReserve(cfg.model, opened.now, cap),
    run: () =>
      runAskModel({
        model: deps.models.language(cfg, picked.key),
        cfg,
        promptText: buildConsultPrompt({ problem, question: req.question, recent: req.recent, attempted: req.attempted, tutorWrote }),
        image: image.image,
        system: consultSystem(req.show_me_ok === true, showsTutorWork),
        maxOutputTokens: opened.student.origin === "free" ? cap : undefined,
      }),
    count: countModelResult,
  });
  if (!paid.ok) return refuse(ctx, paid.refusal);
  const answered = paid.value;
  if (answered.kind === "failed") return ctx.fail(answered.status, answered.error, answered.label, `${answered.error}:${answered.label}`);
  ctx.note(usageFields(answered.usage));
  if (!answered.text) return done(NO_ANSWER_TEXT, cfg.model, "empty_answer");
  // The one answer that is not words: the student asked to be shown. Checked before the answer guard (there is no text to guard).
  if (req.show_me_ok === true && answered.text.trim() === SHOW_ME_MARKER) {
    ctx.note({ show_me: true, answer_chars: 0 });
    logLine("info", { request_id: ctx.id, endpoint: ctx.endpoint, event: "consult_show_me", problem_kind: problem.own ? "own" : problem.teach ? "teach" : "bank" });
    return ctx.respond(200, { answer_text: "", show_me: true, ...echo, model: cfg.model, latency_ms: Date.now() - ctx.startedAt }, "ok", "show_me");
  }
  // The student asked for the next written step: the iPad writes it, so there are no words. Only offered with show_me_ok and written lines.
  if (req.show_me_ok === true && showsTutorWork && answered.text.trim() === SHOW_ME_NEXT_MARKER) {
    ctx.note({ show_me_next: true, answer_chars: 0 });
    logLine("info", { request_id: ctx.id, endpoint: ctx.endpoint, event: "consult_show_me_next", problem_kind: problem.own ? "own" : problem.teach ? "teach" : "bank", tutor_wrote_lines: tutorWrote.length });
    return ctx.respond(200, { answer_text: "", show_me_next: true, ...echo, model: cfg.model, latency_ms: Date.now() - ctx.startedAt }, "ok", "show_me_next");
  }
  // The tutor wrote its work on the page, so the answer is already visible there: nothing to guard (logged, so a skipped guard is never silent).
  if (showsTutorWork) {
    ctx.note({ answer_guard: "skipped_tutor_wrote" });
    return done(answered.text, cfg.model, "answered");
  }
  const guarded = guardSpokenAnswer(problem, answered.text);
  if (guarded.withheld) {
    ctx.note({ answer_withheld: true });
    return done(guarded.text, cfg.model, "answer_withheld");
  }
  return done(answered.text, cfg.model, "answered");
}
