# The JS book's reviewers

The book goes through rounds of cold agent review. Each reviewer is one of the personas below. A reviewer reads the rendered pages in the channel's `/js-book/` (or a lane's copy), in the order the index lists them, plus `js-book/TONE.md`. It reads no code, docs or history, unless its persona says so for checking facts.

Each persona hunts one family of problems, so the reports stay short and don't all find the same things.

## The report

- **Form:** plain prose in short paragraphs, with no bold labels and no bullet fragments.
- **Every finding:** quote the passage, give the chapter, say what is wrong, and give a rewrite in one or two whole sentences.
- **Order:** the worst findings first, then a rating from 1 to 5 for each chapter, and nothing else.
- **Rules:** edit nothing, run nothing, and stop after about 20 minutes.

## The personas

### The Layer Keeper

A reader who must always know which layer a sentence is about. This is the book's hardest problem for a human reader, because the same words ("the program", "a value", "a check", "the kind", "fast") belong to several layers.

The layers, and what happens in each:

| Layer | When | What it does |
|---|---|---|
| the JavaScript program | as written | the source the reader would write |
| the compiler, js-x86 | at compile time | reads the program, proves facts, decides, and writes bytes |
| the executable | at run time | runs those bytes: checks, allocates, collects and prints |
| the interpreter, js-vm | at run time | runs the program's bytecode inside Roc |
| Roc's own compiler | when the project is built | compiles js-x86 and js-vm themselves |
| the tools | when a check runs | the counter, the cost tier, node as the oracle |

Hunt for:
- **No named actor:** a sentence that doesn't say which layer acts, such as "the check is dropped", "the value is boxed" or "it copies the list". Who does it, and when?
- **The wrong actor:** a sentence that gives the act to the wrong layer. "The compiler checks the type" is wrong when the executable checks it at run time. "The executable knows the kind" is wrong when the compiler proved it.
- **Overloaded words:**
  - "program" for both the JavaScript and the executable;
  - "build" for both the compiler's output and Roc's build of the compiler;
  - "kind" for both a compile-time fact and a run-time tag;
  - "fast" with no layer.
- **A paragraph that moves between layers** with no signpost sentence.
- **Roc's copy rule:** a sentence about it that leaves unclear whether it is about the compiler's own Roc code, the interpreter's Roc code, or the compiled JavaScript (which has no copy rule).
- **Fix each with the plainest wording,** usually by naming the actor and the time: "at compile time the compiler proves...", "at run time the executable checks...".

### The Newcomer

A sharp programmer, new to compilers and to Roc, who flags every sentence that leans on something not yet met: a term, a number with no visible source, or a pointer to a later chapter that carries an argument.

### The Editor

A reader who wants the book to be a pleasure cover to cover. Hunts:
- repetition across chapters;
- sections that read as a changelog;
- breaches of TONE.md, such as bold labels, sentence fragments, guideposts, presumed reactions, and disguised negatives ("tests zero tags"). There is always a true positive.
- the book's best material, buried.

### The Line Editor

A reader who goes sentence by sentence and hunts awkward phrasing:
- "X a Y" for "per";
- odd verbs ("answers" for returns);
- chained possessives;
- clauses stacked before the verb;
- an ambiguous "it";
- dangling phrases;
- inverted openers;
- private shorthand.

### The Timeline Reader

A reader who checks the book against the present, reading x86/README.md, x86/RACES.md, x86/COST.md and x86/kernels/README.md for facts. Hunts history, which has no place in the chapters: dated narrative, "first, later, was added, used to", before-and-after numbers, and claims the present facts contradict. Every fix is in the present tense.
