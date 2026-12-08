// textrace.js: Rocco's text layout (Braeden Foster's rocco-engine,
// packages/ui/Ui.roc and Font.roc at b1194ae), in doubles, run ROUNDS
// times over Rocco's own text corpus (packages/ui/TextCorpus.roc). Each
// routine below is one of Rocco's, carried line for line, the same
// expressions in the same order: a Roc record is a plain object, a tag of a
// Roc tag union an object with a `kind` field (`{ kind: "After", char }`
// for `After(char)`, `{ kind: "LineStart" }` for `LineStart`), a Roc
// List(U8) of UTF-8 bytes a string read by `charCodeAt` (every text here is
// ASCII, one byte a character), a `sublist` a `slice`, and F32 a number (a
// double). The name is Rocco's, in camel case (penByte is Ui.roc's
// pen_byte). benchmark_races/text/README.md lists every routine with its line in
// Ui.roc, and every difference from Rocco and between the three
// contestants.
//
// A round wraps each of the corpus's texts at WIDTHS widths, from 8 pixels
// to 944 (the round's number mod 4 added, so no round is another's), then
// measures every line, cuts every line and the whole text to the width with
// `fit`, and adds to three checksums: the lines' count, their widths (each
// times 1,000, truncated) and the cut texts' bytes (a hash mod 1,000,003).
// Every operation on a width is + - * / or a comparison, which IEEE rounds
// the same way in all three contestants, so all three print the same sums.
//
// Shaped for js-x86 within the races' rules (benchmark_races/fib/README.md): the
// font's tables and the corpus are made in `main` and passed down, since
// js-x86 keeps a top-level variable a function reads in a cell of unknown
// kind; a `const` of a number literal is known, so Font.roc's numbers stay
// top-level constants.

const ROUNDS = 3000; // about a minute compiled; benchmark_races/run_text_race.shale's rounds= writes a copy with another
const WIDTHS = 40;

// ── Font.roc (Rocco's, generated there from engine/font_baked.odin) ──────

const FONT_FIRST = 32;
const FONT_LAST = 126;
const FONT_BAKE_SIZE = 32;
const FONT_LINE_HEIGHT = 32;

// Font.advances and Font.kerns, number for number: the advance of each
// character from FONT_FIRST to FONT_LAST, and row i's kern pairs whose
// first character is FONT_FIRST + i, in pixels at FONT_BAKE_SIZE.
function fontTables() {
  return {
    advances: [
      7.225806, 7.2516127, 7.7677417, 16.903225, 15.329032, 23.92258, 18.193548, 4.129032,
      7.7419353, 7.7419353, 11.174193, 15.535483, 5.2903223, 9.496774, 5.2903223, 9.7290325,
      16.72258, 10.374193, 14.167742, 14.812903, 15.845161, 15.045161, 15.432258, 13.16129,
      15.870968, 15.432258, 5.2903223, 5.2903223, 14.2709675, 15.535483, 14.2709675, 13.419354,
      20.129032, 16.154839, 15.974194, 16.929031, 17.367743, 14.632257, 14.141935, 18.32258,
      17.806452, 10.683871, 13.16129, 16.180645, 13.9096775, 21.16129, 17.780645, 18.76129,
      15.509677, 19.432259, 15.948387, 15.380645, 14.4, 17.806452, 15.2, 21.67742,
      16.07742, 15.354838, 15.6645155, 8.129032, 9.7290325, 8.129032, 14.245161, 10.219355,
      6.916129, 13.574193, 14.606451, 12.903226, 14.554838, 13.9096775, 8.025806, 14.451612,
      14.0903225, 7.1741934, 6.5548387, 12.645161, 6.167742, 21.703226, 14.0903225, 14.245161,
      14.606451, 14.864516, 8.774194, 12.154839, 8.36129, 13.832258, 11.380645, 16.877419,
      11.896774, 11.070968, 11.870968, 8.232258, 6.012903, 8.232258, 14.32258,
    ],
    kerns: [
      [],
      [],
      [],
      [],
      [],
      [],
      [],
      [],
      [{ second: 55, advance: 0.8 }],
      [],
      [],
      [],
      [{ second: 103, advance: -0.5419355 }],
      [{ second: 49, advance: -1.2129033 }, { second: 50, advance: -0.8 }, { second: 52, advance: 0.8 }, { second: 55, advance: -1.4193548 }],
      [{ second: 103, advance: -0.5419355 }],
      [{ second: 47, advance: -2.451613 }],
      [{ second: 50, advance: -0.49032256 }],
      [{ second: 41, advance: 0.41290322 }],
      [{ second: 52, advance: -0.20645161 }],
      [],
      [{ second: 53, advance: -0.49032256 }, { second: 57, advance: -0.56774193 }],
      [{ second: 57, advance: -0.41290322 }],
      [{ second: 49, advance: -0.59354836 }, { second: 50, advance: -0.49032256 }],
      [{ second: 37, advance: 0.8 }, { second: 45, advance: -1.4193548 }, { second: 49, advance: 0.7225806 }, { second: 52, advance: -1.2129033 }, { second: 55, advance: 0.92903227 }, { second: 56, advance: -1.2129033 }],
      [{ second: 37, advance: -0.82580644 }, { second: 49, advance: -0.7225806 }, { second: 55, advance: -0.49032256 }, { second: 57, advance: -0.59354836 }],
      [{ second: 52, advance: -0.59354836 }, { second: 55, advance: -0.49032256 }, { second: 56, advance: -0.59354836 }],
      [],
      [],
      [],
      [],
      [],
      [],
      [],
      [{ second: 65, advance: 0.49032256 }, { second: 67, advance: -0.9548387 }, { second: 71, advance: -0.9548387 }, { second: 79, advance: -0.9548387 }, { second: 81, advance: -0.9548387 }, { second: 84, advance: -1.7032257 }, { second: 85, advance: -0.7225806 }, { second: 86, advance: -1.7290323 }, { second: 87, advance: -1.2129033 }, { second: 89, advance: -1.7032257 }, { second: 108, advance: -0.5419355 }, { second: 116, advance: -0.6967742 }, { second: 117, advance: -0.61935484 }, { second: 118, advance: -1.032258 }, { second: 119, advance: -1.1354839 }, { second: 120, advance: 0.516129 }, { second: 121, advance: -1.032258 }],
      [{ second: 65, advance: -0.49032256 }, { second: 86, advance: -0.49032256 }, { second: 88, advance: -0.49032256 }, { second: 89, advance: -0.7225806 }, { second: 97, advance: -0.3612903 }],
      [{ second: 67, advance: -0.49032256 }, { second: 71, advance: -0.49032256 }, { second: 79, advance: -0.49032256 }, { second: 81, advance: -0.49032256 }, { second: 89, advance: -0.59354836 }],
      [{ second: 65, advance: -0.9806451 }, { second: 73, advance: -0.7225806 }, { second: 84, advance: -0.9806451 }, { second: 86, advance: -0.7225806 }, { second: 87, advance: -0.49032256 }, { second: 88, advance: -0.49032256 }, { second: 89, advance: -1.2129033 }, { second: 90, advance: -0.49032256 }, { second: 97, advance: -0.7225806 }, { second: 122, advance: -0.49032256 }],
      [{ second: 67, advance: -0.49032256 }, { second: 71, advance: -0.49032256 }, { second: 79, advance: -0.49032256 }, { second: 81, advance: -0.49032256 }, { second: 86, advance: 0.43870968 }, { second: 87, advance: 0.46451613 }],
      [{ second: 65, advance: -0.9806451 }, { second: 74, advance: -0.82580644 }, { second: 84, advance: 0.59354836 }, { second: 97, advance: -0.56774193 }],
      [{ second: 84, advance: -0.49032256 }, { second: 86, advance: -0.7225806 }, { second: 89, advance: -1.2129033 }],
      [],
      [{ second: 67, advance: -0.7225806 }, { second: 71, advance: -0.7225806 }, { second: 79, advance: -0.7225806 }, { second: 81, advance: -0.7225806 }, { second: 102, advance: -0.5419355 }, { second: 116, advance: -0.7225806 }],
      [{ second: 65, advance: -0.7225806 }],
      [{ second: 67, advance: -1.2129033 }, { second: 71, advance: -1.2129033 }, { second: 79, advance: -1.2129033 }, { second: 81, advance: -1.2129033 }, { second: 117, advance: -1.1096774 }, { second: 118, advance: -1.2903225 }, { second: 119, advance: -1.2903225 }, { second: 121, advance: -1.2903225 }],
      [{ second: 65, advance: 0.7225806 }, { second: 67, advance: -0.9548387 }, { second: 71, advance: -0.9548387 }, { second: 74, advance: 0.7225806 }, { second: 79, advance: -0.9548387 }, { second: 81, advance: -0.9548387 }, { second: 84, advance: -2.683871 }, { second: 85, advance: -0.5419355 }, { second: 86, advance: -1.7032257 }, { second: 87, advance: -0.9806451 }, { second: 88, advance: 0.7225806 }, { second: 89, advance: -2.1935484 }, { second: 105, advance: -0.49032256 }, { second: 118, advance: -0.9806451 }, { second: 119, advance: -1.2129033 }, { second: 120, advance: 0.7225806 }, { second: 121, advance: -0.9806451 }],
      [],
      [],
      [{ second: 65, advance: -0.9806451 }, { second: 73, advance: -0.7225806 }, { second: 84, advance: -0.9806451 }, { second: 86, advance: -0.7225806 }, { second: 87, advance: -0.49032256 }, { second: 88, advance: -0.49032256 }, { second: 89, advance: -1.2129033 }, { second: 90, advance: -0.49032256 }, { second: 97, advance: -0.7225806 }, { second: 122, advance: -0.49032256 }],
      [{ second: 65, advance: -2.116129 }, { second: 74, advance: -1.7290323 }, { second: 88, advance: -0.7483871 }, { second: 89, advance: -0.49032256 }, { second: 90, advance: -0.49032256 }, { second: 97, advance: -0.7225806 }, { second: 115, advance: -0.49032256 }],
      [{ second: 65, advance: 0.7225806 }, { second: 88, advance: 0.49032256 }, { second: 89, advance: -0.9806451 }, { second: 122, advance: 0.49032256 }],
      [{ second: 65, advance: 0.46451613 }, { second: 67, advance: -0.5419355 }, { second: 71, advance: -0.5419355 }, { second: 79, advance: -0.5419355 }, { second: 81, advance: -0.5419355 }, { second: 89, advance: -0.41290322 }, { second: 103, advance: -0.49032256 }, { second: 117, advance: -0.49032256 }],
      [{ second: 87, advance: -0.49032256 }],
      [{ second: 65, advance: -1.7032257 }, { second: 67, advance: -0.9806451 }, { second: 71, advance: -0.9806451 }, { second: 74, advance: -2.683871 }, { second: 79, advance: -0.9806451 }, { second: 81, advance: -0.9806451 }, { second: 84, advance: 0.56774193 }, { second: 86, advance: 0.9806451 }, { second: 87, advance: 0.7225806 }, { second: 89, advance: 0.49032256 }, { second: 97, advance: -1.4709678 }, { second: 99, advance: -2.2193549 }, { second: 100, advance: -2.2193549 }, { second: 101, advance: -2.2193549 }, { second: 102, advance: 0.49032256 }, { second: 103, advance: -1.7290323 }, { second: 109, advance: -1.7032257 }, { second: 110, advance: -1.7032257 }, { second: 111, advance: -2.2193549 }, { second: 112, advance: -1.4709678 }, { second: 113, advance: -2.2193549 }, { second: 114, advance: -1.4709678 }, { second: 115, advance: -0.9806451 }, { second: 117, advance: -1.4709678 }],
      [{ second: 65, advance: -0.7225806 }],
      [{ second: 65, advance: -1.7290323 }, { second: 67, advance: -0.7225806 }, { second: 71, advance: -0.7225806 }, { second: 74, advance: -0.9806451 }, { second: 79, advance: -0.7225806 }, { second: 81, advance: -0.7225806 }, { second: 84, advance: 0.9806451 }, { second: 86, advance: 0.49032256 }, { second: 87, advance: 0.49032256 }, { second: 89, advance: 0.49032256 }, { second: 97, advance: -0.9806451 }, { second: 99, advance: -1.2129033 }, { second: 100, advance: -1.2129033 }, { second: 101, advance: -1.2129033 }, { second: 103, advance: -1.2129033 }, { second: 109, advance: -0.49032256 }, { second: 110, advance: -0.49032256 }, { second: 111, advance: -1.2129033 }, { second: 113, advance: -1.2129033 }, { second: 115, advance: -0.49032256 }],
      [{ second: 65, advance: -1.2129033 }, { second: 67, advance: -0.49032256 }, { second: 71, advance: -0.49032256 }, { second: 74, advance: -0.7225806 }, { second: 79, advance: -0.49032256 }, { second: 81, advance: -0.49032256 }, { second: 84, advance: 0.7225806 }, { second: 86, advance: 0.49032256 }, { second: 97, advance: -0.7225806 }, { second: 99, advance: -0.59354836 }, { second: 100, advance: -0.59354836 }, { second: 101, advance: -0.59354836 }, { second: 103, advance: -0.7225806 }, { second: 111, advance: -0.59354836 }, { second: 113, advance: -0.59354836 }],
      [{ second: 67, advance: -0.7225806 }, { second: 71, advance: -0.7225806 }, { second: 79, advance: -0.7225806 }, { second: 81, advance: -0.7225806 }, { second: 97, advance: -0.49032256 }, { second: 103, advance: -0.49032256 }, { second: 117, advance: -0.7225806 }, { second: 118, advance: -0.49032256 }, { second: 121, advance: -0.49032256 }],
      [{ second: 65, advance: -1.7032257 }, { second: 67, advance: -1.2129033 }, { second: 71, advance: -1.2129033 }, { second: 74, advance: -1.4709678 }, { second: 79, advance: -1.2129033 }, { second: 81, advance: -1.2129033 }, { second: 84, advance: 0.49032256 }, { second: 86, advance: 0.49032256 }, { second: 97, advance: -1.9612902 }, { second: 99, advance: -2.2193549 }, { second: 100, advance: -2.2193549 }, { second: 101, advance: -2.2193549 }, { second: 103, advance: -2.1935484 }, { second: 111, advance: -2.2193549 }, { second: 113, advance: -2.2193549 }, { second: 115, advance: -1.4709678 }, { second: 117, advance: -0.9806451 }, { second: 120, advance: -0.49032256 }, { second: 122, advance: -0.49032256 }],
      [{ second: 67, advance: -0.7225806 }, { second: 71, advance: -0.7225806 }, { second: 79, advance: -0.7225806 }, { second: 81, advance: -0.7225806 }, { second: 103, advance: -0.7225806 }, { second: 116, advance: -0.7225806 }],
      [],
      [],
      [],
      [],
      [],
      [],
      [],
      [],
      [{ second: 84, advance: -1.2129033 }, { second: 87, advance: -0.7225806 }, { second: 89, advance: -1.9612902 }],
      [],
      [{ second: 84, advance: -1.7032257 }, { second: 86, advance: -0.9806451 }, { second: 87, advance: -0.7225806 }, { second: 88, advance: -0.49032256 }, { second: 89, advance: -1.9612902 }],
      [{ second: 84, advance: 0.7225806 }, { second: 87, advance: 0.49032256 }, { second: 97, advance: -0.8 }, { second: 99, advance: -0.5419355 }, { second: 100, advance: -0.5419355 }, { second: 101, advance: -0.5419355 }, { second: 111, advance: -0.5419355 }, { second: 113, advance: -0.5419355 }],
      [{ second: 89, advance: -1.2129033 }],
      [{ second: 84, advance: -1.4709678 }, { second: 87, advance: -0.7225806 }, { second: 89, advance: -1.7032257 }, { second: 99, advance: -0.28387097 }, { second: 100, advance: -0.28387097 }, { second: 101, advance: -0.28387097 }, { second: 103, advance: -0.3612903 }, { second: 111, advance: -0.28387097 }, { second: 113, advance: -0.28387097 }, { second: 116, advance: -0.33548388 }],
      [],
      [{ second: 106, advance: 0.61935484 }],
      [{ second: 65, advance: 0.7225806 }, { second: 67, advance: -0.49032256 }, { second: 71, advance: -0.49032256 }, { second: 79, advance: -0.49032256 }, { second: 81, advance: -0.49032256 }, { second: 99, advance: -0.38709676 }, { second: 100, advance: -0.38709676 }, { second: 101, advance: -0.38709676 }, { second: 111, advance: -0.38709676 }, { second: 113, advance: -0.38709676 }, { second: 116, advance: -0.30967742 }],
      [{ second: 44, advance: 0.87741935 }, { second: 46, advance: 0.87741935 }, { second: 88, advance: 0.49032256 }, { second: 105, advance: -0.49032256 }, { second: 112, advance: 0.5419355 }, { second: 118, advance: 0.30967742 }, { second: 121, advance: 0.30967742 }],
      [{ second: 84, advance: -1.4709678 }, { second: 87, advance: -0.7225806 }, { second: 89, advance: -1.7032257 }, { second: 99, advance: -0.28387097 }, { second: 100, advance: -0.28387097 }, { second: 101, advance: -0.28387097 }, { second: 103, advance: -0.3612903 }, { second: 111, advance: -0.28387097 }, { second: 113, advance: -0.28387097 }, { second: 116, advance: -0.33548388 }],
      [{ second: 84, advance: -1.4709678 }, { second: 87, advance: -0.7225806 }, { second: 89, advance: -1.7032257 }, { second: 99, advance: -0.28387097 }, { second: 100, advance: -0.28387097 }, { second: 101, advance: -0.28387097 }, { second: 103, advance: -0.3612903 }, { second: 111, advance: -0.28387097 }, { second: 113, advance: -0.28387097 }, { second: 116, advance: -0.33548388 }],
      [],
      [],
      [{ second: 84, advance: -1.2129033 }, { second: 89, advance: -0.7225806 }],
      [{ second: 87, advance: 0.7225806 }, { second: 97, advance: -0.38709676 }, { second: 102, advance: 0.49032256 }, { second: 116, advance: 0.41290322 }, { second: 118, advance: 0.67096776 }, { second: 119, advance: 0.61935484 }, { second: 120, advance: 0.5419355 }, { second: 121, advance: 0.67096776 }],
      [{ second: 74, advance: 0.5419355 }, { second: 84, advance: -0.9806451 }, { second: 86, advance: -0.49032256 }, { second: 89, advance: -1.4451612 }],
      [{ second: 65, advance: 0.61935484 }, { second: 89, advance: -0.7225806 }],
      [{ second: 84, advance: -1.8064516 }, { second: 89, advance: -1.0064516 }],
      [{ second: 65, advance: -1.4451612 }, { second: 88, advance: -0.49032256 }, { second: 90, advance: -0.49032256 }, { second: 97, advance: -0.49032256 }, { second: 102, advance: 0.5419355 }, { second: 115, advance: 0.5419355 }],
      [{ second: 118, advance: 0.41290322 }, { second: 121, advance: 0.41290322 }],
      [{ second: 65, advance: 0.516129 }, { second: 89, advance: -0.49032256 }],
      [{ second: 65, advance: -1.4451612 }, { second: 88, advance: -0.49032256 }, { second: 90, advance: -0.49032256 }, { second: 97, advance: -0.49032256 }, { second: 102, advance: 0.5419355 }, { second: 115, advance: 0.5419355 }],
      [{ second: 89, advance: -0.49032256 }],
      [],
      [],
      [],
      [],
    ],
  };
}

// ── Ui.roc ────────────────────────────────────────────────────────────────

// Pen and pen_start: x is in pixels at FONT_BAKE_SIZE; prev is LineStart or
// After(char).
function penStart() {
  return { x: 0, prev: { kind: "LineStart" } };
}

// pen_byte: one byte of UTF-8. A character outside the font stands in as
// '?', so a continuation byte adds nothing. The kern goes before the
// advance, as in the host.
function penByte(font, pen, byte) {
  if ((byte & 0xC0) === 0x80) {
    return pen;
  } else {
    const char = byte >= FONT_FIRST && byte <= FONT_LAST ? byte : 63;
    const kerned = pen.prev.kind === "LineStart" ? pen.x : pen.x + kern(font, pen.prev.char, char);
    return { x: kerned + advance(font, char), prev: { kind: "After", char } };
  }
}

// pen_width: bytes.fold(pen_start, pen_byte).x
function penWidth(font, bytes) {
  let pen = penStart();
  for (let i = 0; i < bytes.length; i++) pen = penByte(font, pen, bytes.charCodeAt(i));
  return pen.x;
}

function advance(font, char) {
  return font.advances[char - FONT_FIRST];
}

// kern: the row's first pair whose second is `second`, its advance, or 0.
function kern(font, first, second) {
  const row = font.kerns[first - FONT_FIRST];
  for (const pair of row) {
    if (pair.second === second) return pair.advance;
  }
  return 0;
}

// Ui.measure: the size of one line of `text` at `size`.
function measure(font, text, size) {
  const scale = size / FONT_BAKE_SIZE;
  return { width: penWidth(font, text) * scale, height: FONT_LINE_HEIGHT * scale };
}

// Ui.fit: one line of `text` cut to `width` at `size`, ended with `...`.
// The pen before byte i has walked the whole prefix of i bytes, so three
// dots from it sum the same floats as measure("${prefix}...", size).
function fit(font, text, { size, width }) {
  const scale = size / FONT_BAKE_SIZE;
  const bytes = text;
  if (penWidth(font, bytes) * scale <= width) {
    return text;
  }
  let pen = penStart();
  let kept = { kind: "NoRoom" };
  let index = 0;
  let prefixEnd = { kind: "Empty" };
  for (let i = 0; i < bytes.length; i++) {
    const byte = bytes.charCodeAt(i);
    const isCharStart = (byte & 0xC0) !== 0x80;
    if (isCharStart && prefixEnd.kind !== "Space") {
      const dotted = penByte(font, penByte(font, penByte(font, pen, 46), 46), 46);
      if (dotted.x * scale <= width) {
        kept = { kind: "Prefix", len: index };
      }
    }
    pen = penByte(font, pen, byte);
    index = index + 1;
    prefixEnd = byte === 32 ? { kind: "Space" } : { kind: "Other" };
  }
  if (kept.kind === "NoRoom") return "";
  const prefix = bytes.slice(0, kept.len);
  return `${prefix}...`;
}

// Ui.wrap: the lines the host draws for a Words Text of `text` at `size` in
// a Panel whose room for the text is `width`, by Clay's rule.
function wrap(font, text, { size, width }) {
  const bytes = text;
  const { pieces, minWidth, preferred } = splitPieces(font, bytes, size / FONT_BAKE_SIZE);
  // Clay shrinks a Text in a narrow parent, but not below its widest word,
  // and not at all when the overflow is within its epsilon of 0.01.
  const overflow = width - preferred;
  const box = overflow < -0.01 ? Math.max(minWidth, preferred + overflow) : preferred;
  if (preferred <= box && !text.includes("\n")) {
    return [text];
  }
  const lines = [];
  let lineWidth = 0;
  let lineLen = 0;
  let lineStart = 0;
  for (const piece of pieces) {
    if (piece.kind === "Break") {
      lines.push(lineText(bytes, { start: lineStart, len: lineLen }, { kind: "Trimmed" }));
      lineWidth = 0;
      lineLen = 0;
      lineStart = piece.start;
    } else {
      const word = piece;
      if (lineLen > 0 && lineWidth + word.width > box) {
        lines.push(lineText(bytes, { start: lineStart, len: lineLen }, { kind: "Trimmed" }));
        lineWidth = 0;
        lineLen = 0;
        lineStart = word.start;
      }
      if (lineLen === 0 && word.width > box) {
        lines.push(lineText(bytes, { start: word.start, len: word.len }, { kind: "Whole" }));
        lineStart = word.start + word.len;
      } else {
        lineWidth = lineWidth + word.width;
        lineLen = lineLen + word.len;
      }
    }
  }
  if (lineLen > 0) {
    lines.push(lineText(bytes, { start: lineStart, len: lineLen }, { kind: "Whole" }));
  }
  return lines;
}

// Piece: { kind: "Word", start, len, width } holds its trailing space, if it
// has one; { kind: "Break", start } is a newline, start the byte after it.
// split_pieces: Clay's measured words (clay.h, Clay__MeasureTextCached).
// Each word is measured alone, then the space is added, in Clay's float
// order.
function splitPieces(font, bytes, scale) {
  const space = penWidth(font, " ") * scale;
  const pieces = [];
  let start = 0;
  let index = 0;
  let line = 0;
  let preferred = 0;
  let minWidth = 0;
  for (let i = 0; i < bytes.length; i++) {
    const byte = bytes.charCodeAt(i);
    if (byte === 32 || byte === 10) {
      const len = index - start;
      const width = len > 0 ? penWidth(font, bytes.slice(start, start + len)) * scale : 0;
      minWidth = Math.max(width, minWidth);
      if (byte === 32) {
        pieces.push({ kind: "Word", start, len: len + 1, width: width + space });
        line = line + (width + space);
      } else {
        if (len > 0) {
          pieces.push({ kind: "Word", start, len, width });
        }
        pieces.push({ kind: "Break", start: index + 1 });
        line = line + width;
        preferred = Math.max(line, preferred);
        line = 0;
      }
      start = index + 1;
    }
    index = index + 1;
  }
  const len = index - start;
  if (len > 0) {
    const width = penWidth(font, bytes.slice(start, start + len)) * scale;
    pieces.push({ kind: "Word", start, len, width });
    line = line + width;
    minWidth = Math.max(width, minWidth);
  }
  return { pieces, minWidth, preferred: Math.max(line, preferred) };
}

// line_text: Trimmed drops one last space, as Clay does when a line ends at
// a wrap or a newline. An empty line stays empty.
function lineText(bytes, { start, len }, trim) {
  const kept = trim.kind === "Trimmed" && len > 0 && bytes.charCodeAt(start + len - 1) === 32 ? len - 1 : len;
  return bytes.slice(start, start + kept);
}

// ── TextCorpus.roc ────────────────────────────────────────────────────────

// TextCorpus.cases' texts and sizes, in its order, but for its one text
// that isn't ASCII ("naïve café über"), which js-x86 refuses (README.md).
function corpus() {
  return [
    { text: "A", size: 32 },
    { text: "AV To Ty", size: 32 },
    { text: "Hello world", size: 24 },
    { text: "Hello world", size: 24 },
    { text: "The quick brown fox jumps over the lazy dog", size: 18 },
    { text: "04:41 owner.report owner-P2 if the reviewer finds a problem in the diff, fix it on branch phase3-hud-cut in a new commit", size: 18 },
    { text: "Supercalifragilistic is long", size: 16 },
    { text: "two  spaces  here", size: 20 },
    { text: "trailing space ", size: 20 },
    { text: "trailing space ", size: 20 },
    { text: "line one\nline two", size: 20 },
    { text: "a\n\nb", size: 20 },
    { text: "Tab\there", size: 20 },
    { text: "WWWWWWWW MMMMMMMM", size: 18 },
    { text: "To Vo Ty", size: 13 },
    { text: "Large text wraps", size: 48 },
    { text: "one two", size: 20 },
    { text: "one two", size: 20 },
  ];
}

// ── The race ──────────────────────────────────────────────────────────────

function main() {
  const font = fontTables();
  const cases = corpus();
  let lineCount = 0;
  let widthSum = 0;
  let byteSum = 0;
  for (let round = 0; round < ROUNDS; round++) {
    for (let k = 0; k < WIDTHS; k++) {
      const width = 8 + 24 * k + (round % 4);
      for (const c of cases) {
        const lines = wrap(font, c.text, { size: c.size, width });
        lineCount = lineCount + lines.length;
        for (const line of lines) {
          widthSum = widthSum + Math.trunc(measure(font, line, c.size).width * 1000);
          const cut = fit(font, line, { size: c.size, width });
          for (let i = 0; i < cut.length; i++) byteSum = (byteSum * 31 + cut.charCodeAt(i)) % 1000003;
        }
        const whole = fit(font, c.text, { size: c.size, width });
        for (let i = 0; i < whole.length; i++) byteSum = (byteSum * 31 + whole.charCodeAt(i)) % 1000003;
      }
    }
  }
  console.log(`${ROUNDS} rounds of ${cases.length} texts at ${WIDTHS} widths`);
  console.log(`lines ${lineCount}`);
  console.log(`widths ${widthSum}`);
  console.log(`bytes ${byteSum}`);
}

main();
