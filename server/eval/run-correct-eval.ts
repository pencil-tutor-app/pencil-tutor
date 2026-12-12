// The pointing diagnostic of the tutor's correct action (docs/tutor-ink-plan.md, decisions 1 and 5), one real-model pass. A script, not a CI test:
// it makes real API calls and costs money. It drives the SAME handler the server runs (handleTeach action "correct"), with the real AI SDK
// models, so the prompts, both calls (diagnose, then the check), the schemas and the acceptance rule are the production ones.
//
// The pages are the synthetic messy-handwriting fixtures (server/eval/fixtures/courses-messy): pictures, not Pencil strokes, so this is a
// diagnostic of the model's pointing, not a measurement of real handwriting (make_course_fixtures.py). Before any model ran, the annotator
// looked at the tagged picture of each page (tools/handwriting/tag_pages.py draws what the iPad draws) and wrote which tag numbers cover the
// wrong term (fixtures/courses-messy/annotations.json). The score is the model's tags against those:
//   exact       the model's tags are the annotated tags
//   acceptable  they are another set the annotator accepted (a wider piece with the right replacement)
//   covers      all the annotated tags and more (it would strike correct ink too)
//   partial     some of the annotated tags only (it would leave wrong ink)
//   miss        none of them; none = no correction came back (no slip found, or the check refused)
// and the replacement text is compared with the annotated acceptable texts (spaces removed, minus signs unified); "manual" pages are judged by eye
// from the details file. The correct twins hold no slip: any correction on them is a false correction.
//
// Keys come from the environment (never printed), loaded exec-only:
//   server/node_modules/.bin/tsx --env-file=/path/to/.env.local server/eval/run-correct-eval.ts --out <rows.jsonl> --details <details.json>
// Options: --set wrong|twins|all (default all)   --only id,...   --reps N (default 1)   --max-calls N (default 160)   --budget USD (default 2.5)
// Results: --out (labels, counts and cost per run), --details (also the tags, replacements and explanations: the pages are synthetic and the
// problems are public bank problems).

import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { appendFileSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { LanguageModel } from "ai";
import { apiKeyFor, roleConfig, type Env } from "../lib/config.js";
import type { Deps } from "../lib/gate.js";
import { setLogSink } from "../lib/log.js";
import { realModels, type ModelFactory } from "../lib/models.js";
import { MemoryStudentStore } from "../lib/students-memory.js";
import { handleTeach } from "../lib/teach.js";

const HERE = new URL(".", import.meta.url).pathname;
const REPO = join(HERE, "..", "..");
const FIXTURES = join(HERE, "fixtures", "courses-messy");
const arg = (name: string, fallback?: string) => {
  const i = process.argv.indexOf("--" + name);
  return i >= 0 ? process.argv[i + 1] : fallback;
};
const OUT = arg("out");
const DETAILS = arg("details");
if (!OUT || !DETAILS) throw new Error("--out <rows.jsonl> and --details <details.json> are required");
const SET = arg("set", "all");
const ONLY = arg("only")?.split(",");
const REPS = Number(arg("reps", "1"));
const MAX_CALLS = Number(arg("max-calls", "160"));
const BUDGET = Number(arg("budget", "2.5"));
if (!process.env.OPENAI_API_KEY) throw new Error("OPENAI_API_KEY is not set (load it with --env-file)");

const ENV: Env = { OPENAI_API_KEY: process.env.OPENAI_API_KEY, TEACH_SEAL_KEY: randomBytes(32).toString("hex") };

let providerCalls = 0;
let spent = 0;
// What each model call of the request in flight answered, in order (call 1 diagnose, call 2 check): so the pointing of call 1 is scored even
// when the check refuses the edit, and the check's own answer is on record.
let captured: string[] = [];
function counting(base: ModelFactory): ModelFactory {
  return {
    ...base,
    language(cfg, key) {
      const model = base.language(cfg, key) as unknown as Record<string | symbol, unknown>;
      return new Proxy(model, {
        get(target, prop) {
          if (prop === "doGenerate") {
            return async (...args: unknown[]) => {
              providerCalls += 1;
              if (providerCalls > MAX_CALLS) throw new Error("call cap " + MAX_CALLS + " reached");
              if (spent > BUDGET) throw new Error("budget " + BUDGET + " USD reached");
              const result = (await (target.doGenerate as (...a: unknown[]) => Promise<unknown>).apply(target, args)) as { content?: { type: string; text?: string }[] };
              captured.push((result.content ?? []).filter((c) => c.type === "text").map((c) => c.text ?? "").join(""));
              return result;
            };
          }
          const value = target[prop];
          return typeof value === "function" ? (value as (...a: unknown[]) => unknown).bind(target) : value;
        },
      }) as unknown as LanguageModel;
    },
  };
}

const TOKEN = "K7MQ2XAB";
const students = new MemoryStudentStore();
students.add(TOKEN, { capSeconds: 1_000_000_000 });
const deps: Deps = { env: ENV, models: counting(realModels), students };

const logsByRequest = new Map<string, Record<string, unknown>>();
setLogSink((line) => {
  const parsed = JSON.parse(line) as Record<string, unknown>;
  if (typeof parsed.request_id === "string" && parsed.event === undefined) logsByRequest.set(parsed.request_id, parsed);
});

const post = (body: unknown) =>
  new Request("https://eval.test/api/teach", { method: "POST", headers: { "content-type": "application/json", authorization: "Bearer " + TOKEN }, body: JSON.stringify(body) });

type Annotation = {
  id: string;
  flagged_line: number;
  wrong_tags: number[];
  replacement_ok?: string[];
  also_ok?: { tags: number[]; replacement_ok: string[] }[];
  tag_count?: number;
  scoring: "auto" | "manual";
  note?: string;
};
type ManifestEntry = { id: string; course: string; problem_id: string };

const annotationsPath = join(FIXTURES, "annotations.json");
const annotations: Annotation[] = JSON.parse(readFileSync(annotationsPath, "utf8")).entries;
const manifestRaw = JSON.parse(readFileSync(join(FIXTURES, "manifest.json"), "utf8")) as ManifestEntry[] | Record<string, ManifestEntry>;
const manifest = new Map((Array.isArray(manifestRaw) ? manifestRaw : Object.values(manifestRaw)).map((m) => [m.id, m]));

const picked = annotations.filter((a) => (SET === "all" || (SET === "twins") === (a.wrong_tags.length === 0)) && (!ONLY || ONLY.some((o) => a.id === o || a.id.startsWith(o))));
const tagDir = mkdtempSync(join(tmpdir(), "correct-eval-"));
execFileSync("python3", ["-I", join(REPO, "tools", "handwriting", "tag_pages.py"), "--manifest", join(FIXTURES, "manifest.json"), "--out-dir", tagDir, "--annotations", annotationsPath], { stdio: ["ignore", "ignore", "inherit"] });

const norm = (s: string) => s.replace(/[−–—]/g, "-").replace(/\s+/g, "").replace(/[()]/g, (c) => c).toLowerCase();
const same = (a: number[], b: number[]) => a.length === b.length && [...a].sort().join() === [...b].sort().join();
const sub = (small: number[], big: number[]) => small.every((t) => big.includes(t));

function pointing(a: Annotation, got: number[] | null): { label: string; replacementOk: string[] } {
  if (a.wrong_tags.length === 0) return { label: got ? "false_correction" : "correct_no_correction", replacementOk: [] };
  if (!got) return { label: "none", replacementOk: [] };
  if (same(got, a.wrong_tags)) return { label: "exact", replacementOk: a.replacement_ok ?? [] };
  const alt = (a.also_ok ?? []).find((x) => same(got, x.tags));
  if (alt) return { label: "acceptable", replacementOk: alt.replacement_ok };
  if (sub(a.wrong_tags, got)) return { label: "covers", replacementOk: [] };
  if (got.some((t) => a.wrong_tags.includes(t))) return { label: "partial", replacementOk: [] };
  return { label: "miss", replacementOk: [] };
}

const METRIC = /^(status|reason|latency_ms|model|level|action|slip_found|strike_ok|edit_ok|tags_returned|replacement_chars|checker|est_cost_usd|.*(_ms|_tokens|_est_cost_usd))$/;
const rows: Record<string, unknown>[] = [];
const details: Record<string, unknown>[] = [];

async function main() {
  for (const a of picked) {
    const entry = manifest.get(a.id);
    if (!entry) throw new Error("no manifest entry for " + a.id);
    const tagged = JSON.parse(readFileSync(join(tagDir, a.id + ".tags.json"), "utf8")) as { flagged_line: number; tags: { id: number; x: number; y: number; w: number; h: number }[] };
    if (a.tag_count !== undefined && tagged.tags.length !== a.tag_count) {
      throw new Error(a.id + ": the page has " + tagged.tags.length + " tags now but the annotator read " + a.tag_count + ": the clustering changed, re-annotate");
    }
    const image = readFileSync(join(tagDir, a.id + ".png")).toString("base64");
    for (let rep = 1; rep <= REPS; rep++) {
      const started = Date.now();
      captured = [];
      const res = await handleTeach(post({
        action: "correct", session_id: "correct-eval", course: entry.course, problem_id: entry.problem_id, drawing_revision: 1,
        image_png_base64: image, flagged_line: a.flagged_line, tags: tagged.tags,
      }), deps);
      const json = (await res.json()) as { correction: { tags: number[]; replacement: string; explanation: string } | null; reason: string | null; request_id?: string; error?: string };
      const log = logsByRequest.get(String(json.request_id)) ?? {};
      if (typeof log.est_cost_usd === "number") spent += log.est_cost_usd;
      const got = json.correction ? json.correction.tags : null;
      const score = pointing(a, got);
      const replacementMatch = json.correction && score.replacementOk.length ? score.replacementOk.some((r) => norm(r) === norm(json.correction!.replacement)) : null;
      const outcome = json.error ? "error" : json.correction ? "applied" : (json.reason ?? "none");
      // Call 1's own answer: what it pointed at, whether or not the check let it through.
      let diagnosed: { slip_found?: boolean; tags?: number[]; replacement?: string; flagged_line_as_read?: string; explanation?: string } = {};
      try { diagnosed = JSON.parse(captured[0] ?? "{}"); } catch { /* call 1 did not return JSON */ }
      const call1Tags = diagnosed.slip_found && diagnosed.tags?.length ? diagnosed.tags : null;
      const call1 = pointing(a, call1Tags);
      const call1Replacement = call1Tags && call1.replacementOk.length ? call1.replacementOk.some((r) => norm(r) === norm(diagnosed.replacement ?? "")) : null;
      const row: Record<string, unknown> = {
        ...Object.fromEntries(Object.entries(log).filter(([k]) => METRIC.test(k))),
        step: a.id + ":" + rep, page: a.wrong_tags.length ? "wrong" : "twin", http: res.status, result: outcome, final_pointing: score.label, final_replacement_matches: replacementMatch,
        call1_pointing: call1.label, call1_replacement_matches: call1Replacement, scoring: a.scoring,
        wall_ms: Date.now() - started, providerCallsSoFar: providerCalls, spentSoFar: Math.round(spent * 1e4) / 1e4,
      };
      rows.push(row);
      appendFileSync(OUT!, JSON.stringify(row) + "\n");
      details.push({
        step: row.step, id: a.id, flagged_line: a.flagged_line, annotated_tags: a.wrong_tags, annotated_replacement: a.replacement_ok ?? [], tags_read: (a as unknown as { tags_read?: string[] }).tags_read,
        wrong_row: (a as unknown as { wrong_row_as_written?: string }).wrong_row_as_written, correct_row: (a as unknown as { correct_row?: string }).correct_row,
        result: outcome, final_pointing: score.label, final_replacement_matches: replacementMatch, final_tags: got, final_replacement: json.correction?.replacement ?? null, final_explanation: json.correction?.explanation ?? null,
        call1_pointing: call1.label, call1_replacement_matches: call1Replacement, call1_tags: diagnosed.tags ?? null, call1_replacement: diagnosed.replacement ?? null, call1_slip_found: diagnosed.slip_found ?? null,
        call1_read_line: diagnosed.flagged_line_as_read ?? null, call1_explanation: diagnosed.explanation ?? null, check_answer: captured[1] ? (() => { try { return JSON.parse(captured[1]!); } catch { return null; } })() : null,
        est_cost_usd: log.est_cost_usd ?? null, wall_ms: row.wall_ms,
      });
      console.error(a.id + ":" + rep + " -> " + outcome + " | call1 " + call1.label + (call1Replacement === null ? "" : " repl=" + call1Replacement) + " | final " + score.label + " spent=" + spent.toFixed(4) + " calls=" + providerCalls);
    }
  }
}

main()
  .then(() => {
    writeFileSync(DETAILS!, JSON.stringify({ providerCalls, spent: Math.round(spent * 1e4) / 1e4, rows, details }, null, 1));
    console.error("done: " + providerCalls + " provider calls, about " + spent.toFixed(4) + " USD estimated. Details in " + DETAILS);
  })
  .catch((err) => {
    writeFileSync(DETAILS!, JSON.stringify({ providerCalls, spent, rows, details, stoppedBy: err instanceof Error ? err.message : "failed" }, null, 1));
    console.error(err instanceof Error ? err.name + ": " + err.message : "eval failed");
    console.error("provider calls made: " + providerCalls + ", spent about " + spent.toFixed(4) + " USD");
    process.exit(1);
  });
