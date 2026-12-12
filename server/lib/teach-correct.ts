import type { RoleConfig } from "./config.js";
import type { Deps } from "./gate.js";
import type { ImageInfo } from "./image.js";
import type { ModelFailure } from "./models.js";
import {
  buildCheckPrompt,
  buildDiagnosePrompt,
  CHECK_SYSTEM,
  CheckOutputSchema,
  DIAGNOSE_SYSTEM,
  DiagnoseOutputSchema,
  type CorrectTag,
} from "./correct-policy.js";
import type { Problem } from "./problems.js";
import { runStructuredWithImage } from "./teach-models.js";
import type { UsageReport } from "./usage.js";

// The two-call check behind the `correct` action of /api/teach (docs/tutor-ink-plan.md, Revision 3, decision 1). Same shape as
// checkStatement in teach.ts: this file runs the calls and decides, teach.ts answers and logs.

// What the iPad draws when the scripted gate is open: strike the first tag, write this above it. No model call.
export const SCRIPTED_CORRECTION = { tags: [1], replacement: "x = 4", explanation: "The last number is not what the line before gives you." };

export type Correction = { tags: number[]; replacement: string; explanation: string };

export type CorrectVerdict =
  | "accepted"
  | "no_slip_found"
  | "no_tags"
  | "bad_tags"
  | "empty_replacement"
  | "same_as_line"
  | "strike_not_exact"
  | "edit_not_right"
  | "malformed"
  | "check_malformed"
  | "error";

export type CorrectChecked = {
  verdict: CorrectVerdict;
  correction: Correction | null;
  // The labels of the two calls, for the log line. Undefined when that call did not answer.
  slipFound?: boolean;
  strikeOk?: boolean;
  editOk?: boolean;
  tagsReturned?: number;
  replacementChars?: number;
  diagnose?: UsageReport;
  check?: UsageReport;
  failure?: ModelFailure;
};

const sameText = (a: string, b: string): boolean => a.replace(/\s+/g, " ").trim() === b.replace(/\s+/g, " ").trim();

// Call 1 (diagnose) sees the page, the problem, the flagged line and the tags, and points. No slip found ends it (call 2 is not paid for).
// Anything wrong with the pointing itself (a tag the request did not draw, nothing to write, a replacement that is the old line) is
// refused without call 2. Otherwise call 2 (check, a fresh prompt that never sees call 1's explanation) looks at the same page again.
// Accepted only when both of its answers are true. Never retried, never regenerated.
export async function checkCorrection(
  deps: Deps,
  checker: { cfg: RoleConfig; key: string },
  item: { problem: Problem; image: ImageInfo; flaggedLine: number; tags: CorrectTag[]; maxOutputTokens?: number },
): Promise<CorrectChecked> {
  const model = deps.models.language(checker.cfg, checker.key);
  const diagnosed = await runStructuredWithImage({
    model,
    cfg: checker.cfg,
    system: DIAGNOSE_SYSTEM,
    prompt: buildDiagnosePrompt({ problem: item.problem, flaggedLine: item.flaggedLine, tags: item.tags }),
    image: item.image,
    schema: DiagnoseOutputSchema,
    maxOutputTokens: item.maxOutputTokens,
  });
  if (diagnosed.kind === "failed") return { verdict: "error", correction: null, failure: diagnosed };
  // An answer that does not parse, or breaks a length limit, is not a correction: nothing is cut.
  if (diagnosed.kind !== "object") return { verdict: "malformed", correction: null, diagnose: diagnosed.usage };

  const d = diagnosed.value;
  const tags = [...new Set(d.tags)];
  const replacement = d.replacement.trim();
  const explanation = d.explanation.trim();
  const base = { slipFound: d.slip_found, tagsReturned: tags.length, replacementChars: replacement.length, diagnose: diagnosed.usage };
  if (!d.slip_found) return { ...base, verdict: "no_slip_found", correction: null };

  const known = new Set(item.tags.map((t) => t.id));
  const refusal: CorrectVerdict | undefined =
    tags.length === 0 ? "no_tags" : !tags.every((id) => known.has(id)) ? "bad_tags" : replacement === "" ? "empty_replacement" : sameText(replacement, d.flagged_line_as_read) ? "same_as_line" : undefined;
  if (refusal) return { ...base, verdict: refusal, correction: null };

  const checked = await runStructuredWithImage({
    model,
    cfg: checker.cfg,
    system: CHECK_SYSTEM,
    prompt: buildCheckPrompt({
      problem: item.problem,
      earlierLines: d.earlier_lines,
      flaggedLineAsRead: d.flagged_line_as_read,
      chosen: item.tags.filter((t) => tags.includes(t.id)),
      replacement,
    }),
    image: item.image,
    schema: CheckOutputSchema,
    maxOutputTokens: item.maxOutputTokens,
  });
  if (checked.kind === "failed") return { ...base, verdict: "error", correction: null, failure: checked };
  if (checked.kind !== "object") return { ...base, verdict: "check_malformed", correction: null, check: checked.usage };

  const { strike_covers_the_slip: strikeOk, edited_line_is_right: editOk } = checked.value;
  const verdict: CorrectVerdict = !strikeOk ? "strike_not_exact" : !editOk ? "edit_not_right" : "accepted";
  return { ...base, verdict, correction: verdict === "accepted" ? { tags, replacement, explanation } : null, strikeOk, editOk, check: checked.usage };
}
