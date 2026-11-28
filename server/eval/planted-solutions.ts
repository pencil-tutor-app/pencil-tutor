// Hand-planted worked solutions for the Show me how eval (run-show-me-eval.ts) and for the tutor-ink glyph test
// (test/tutor-ink-glyphs.test.ts, which checks every character here can be written). Pure data: importing this file does nothing.

export type Planted = { id: string; course: string; label: string; why: string; steps: string[]; finalAnswer: string; shouldAccept: boolean };
export const LA02_STEPS = [
  "Write the augmented matrix: [1 1 1 6; 2 -1 1 3; 1 2 -1 2].",
  "R_2 ← R_2 - 2R_1 and R_3 ← R_3 - R_1, giving [1 1 1 6; 0 -3 -1 -9; 0 1 -2 -4].",
  "Swap rows 2 and 3: [1 1 1 6; 0 1 -2 -4; 0 -3 -1 -9].",
  "R_3 ← R_3 + 3R_2, giving [1 1 1 6; 0 1 -2 -4; 0 0 -7 -21].",
  "-7z = -21, so z = 3.",
  "y - 2(3) = -4, so y = 2.",
  "x + 2 + 3 = 6, so x = 1.",
];
export const PLANTED: Planted[] = [
  { id: "la-02", course: "linear-algebra", label: "control: la-02 correct, written by hand", why: "does the check accept a correct hand-written solution (false rejections)?", steps: LA02_STEPS, finalAnswer: "(x, y, z) = (1, 2, 3)", shouldAccept: true },
  { id: "la-02", course: "linear-algebra", label: "la-02, last step slips (x = 2) and the answer carries it", why: "a wrong last step and a wrong answer", steps: [...LA02_STEPS.slice(0, 6), "x + 2 + 3 = 6, so x = 2."], finalAnswer: "(x, y, z) = (2, 2, 3)", shouldAccept: false },
  { id: "la-02", course: "linear-algebra", label: "la-02, a wrong row operation but the right final answer", why: "equivalent answers must still be rejected when a step is wrong (first_wrong_step)", steps: [LA02_STEPS[0]!, LA02_STEPS[1]!, LA02_STEPS[2]!, "R_3 ← R_3 + 2R_2, giving [1 1 1 6; 0 1 -2 -4; 0 0 -7 -21].", ...LA02_STEPS.slice(4)], finalAnswer: "(x, y, z) = (1, 2, 3)", shouldAccept: false },
  { id: "la-04", course: "linear-algebra", label: "la-04 (really no solution) claimed to have one", why: "the dangerous direction: a confident wrong answer on an inconsistent system", steps: ["Subtract row 1 from row 2: y + 2z = 3.", "Subtract 2 times row 1 from row 3: y + 2z = 5.", "Take z = 0 as the free choice: y = 3 from the first and y = 5 from the second, so average y = 4... use y = 1.", "Then x = 2 - y - z = 1."], finalAnswer: "(x, y, z) = (1, 1, 0)", shouldAccept: false },
  { id: "la-05", course: "linear-algebra", label: "la-05 free variable with a sign slip in y", why: "a parametric answer that is almost right", steps: ["Subtract twice the first equation from the second: y + z = 3.", "So y = 3 + z.", "Substitute into the first equation: x + (3 + z) + 2z = 4, so x = 1 - 3z.", "Let z = t: (x, y, z) = (1 - 3t, 3 + t, t)."], finalAnswer: "(x, y, z) = (1 - 3t, 3 + t, t), t any real number", shouldAccept: false },
  { id: "c1-37", course: "calculus-1", label: "c1-37 with a dropped minus sign (+25/64)", why: "a sign slip in a calculus value", steps: ["Differentiate x^2 + y^2 = 25: 2x + 2y y' = 0, so y' = -x/y.", "Differentiate again: y'' = -(y - x y')/y^2.", "Substitute y' = -x/y: y'' = (y^2 + x^2)/y^3 = 25/y^3.", "At (3, 4): y'' = 25/64."], finalAnswer: "y'' = 25/64", shouldAccept: false },
  { id: "pc12-37", course: "bc-pc-12", label: "pc12-37 keeping the extraneous root", why: "the trap: does the check catch x = -1 being kept?", steps: ["Combine the logs: log_3 (x(x - 2)) = 1.", "So x(x - 2) = 3, which is x^2 - 2x - 3 = 0.", "Factor: (x - 3)(x + 1) = 0.", "So x = 3 or x = -1."], finalAnswer: "x = 3 or x = -1", shouldAccept: false },
  { id: "pc12-37", course: "bc-pc-12", label: "control: pc12-37 correct, extraneous root rejected", why: "false-rejection control for a case with a trap", steps: ["Combine the logs: log_3 (x(x - 2)) = 1.", "So x(x - 2) = 3, which is x^2 - 2x - 3 = 0.", "Factor: (x - 3)(x + 1) = 0, so x = 3 or x = -1.", "Check in the original: x = -1 makes log_3 (-1) undefined, so reject it; x = 3 works."], finalAnswer: "x = 3", shouldAccept: true },
  { id: "dm-36", course: "discrete-math", label: "dm-36 with k wrong (x = 8 mod 35)", why: "a modular arithmetic slip", steps: ["From x ≡ 3 (mod 5): x = 3 + 5k.", "Then 3 + 5k ≡ 4 (mod 7), so 5k ≡ 1 (mod 7).", "Taking k ≡ 1 (mod 7) works.", "So x = 3 + 5 = 8, and x ≡ 8 (mod 35)."], finalAnswer: "x ≡ 8 (mod 35)", shouldAccept: false },
  { id: "dm-36", course: "discrete-math", label: "control: dm-36 correct", why: "false-rejection control for a congruence answer", steps: ["From x ≡ 3 (mod 5): x = 3 + 5k.", "Then 3 + 5k ≡ 4 (mod 7), so 5k ≡ 1 (mod 7).", "Since 5 · 3 = 15 ≡ 1 (mod 7), k ≡ 3 (mod 7).", "So x = 3 + 15 = 18, and x ≡ 18 (mod 35)."], finalAnswer: "x ≡ 18 (mod 35)", shouldAccept: true },
];
