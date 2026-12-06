## This module holds the heap's checks: each check that can stop the
## program, its text, and the stop it jumps to.
import Assembly
import Emit
import HeapKinds
import RuntimeBuilders

HeapChecks :: [].{

	## **THE HEAP'S CHECKS, EACH WITH ITS OWN TEXT.** Each check that can stop
	## the program: its name (its label, `bad(name)`), what it found, and its
	## subject, which the stop's detail names: the block whose header is at
	## `r9`, the page that starts at `r8`, or neither (a count over the whole
	## heap). The collector's trace jumps to `unknown_kind`; the walk and its
	## lists' and header's checks to the rest.
	heap_checks : List(HeapChecks.HeapCheck)
	heap_checks = fixed_checks.concat(pointer_checks)

	## A heap check, as `heap_checks` lists them.
	HeapCheck : {
		name : Str,
		text : Str,
		subject : [Block, Page, Address, Whole],
	}

	## The name of a check of a kind's pointer word at `at`.
	pointer_check : {
		kind : HeapKinds.BlockKind,
		at : I64,
		what : Str,
	} -> Str
	pointer_check = |
		{ kind, at, what },
	| "pointer_${what}_${HeapKinds.kind_word(kind)}_${at.to_str()}"

	## The label a heap check jumps to when it fails.
	bad : Str -> Str
	bad = |name| "runtime_heap_bad_${name}"

	## The label of a heap check's text.
	check_text : Str -> Str
	check_text = |name| "runtime_text_heap_bad_${name}"

	## Each check's stop: its text in `rsi`, then the stop that keeps its
	## subject.
	checks_items : List(Assembly.Statement)
	checks_items =
		HeapChecks.heap_checks
			.map(
				|{ name, text: _, subject }| {
					stop =
						match subject {
							Block => RuntimeBuilders.heap_block_stop
							Page => RuntimeBuilders.heap_page_stop
							Address => RuntimeBuilders.heap_address_stop
							Whole => RuntimeBuilders.heap_stop
						}
					[
						Emit.mark(HeapChecks.bad(name)),
						Emit.address_of(Rsi, HeapChecks.check_text(name)),
						Emit.jmp(stop),
					]
				},
			)
			.join()
}

## The checks every heap has, whatever its kinds.
fixed_checks : List(HeapChecks.HeapCheck)
fixed_checks = [
	{
		name: "unknown_kind",
		text: "the collector traced a block of no known kind",
		subject: Block,
	},
	{
		name: "free_page_counted",
		text: "the heap walk found a free page whose count of marked blocks is not 0",
		subject: Page,
	},
	{
		name: "page_class",
		text: "the heap walk found a page whose table byte names no size class",
		subject: Page,
	},
	{
		name: "marked_past_count",
		text: "the heap walk found a marked block past its page's count of marked blocks",
		subject: Block,
	},
	{
		name: "free_in_block",
		text: "the heap walk found a block not taken that lies inside a block taken",
		subject: Block,
	},
	{
		name: "page_marks_left",
		text: "the heap walk found a page with fewer marked blocks than its count",
		subject: Page,
	},
	{
		name: "large_counted",
		text: "the heap walk found a large block's page whose count of marked blocks is not 0",
		subject: Page,
	},
	{
		name: "large_past_end",
		text: "the heap walk found a large block reaching past the heap's last page",
		subject: Page,
	},
	{
		name: "large_rest",
		text: "the heap walk found a large block's later page not marked as one",
		subject: Page,
	},
	{
		name: "list_long",
		text: "the heap walk found free lists longer than the free blocks it counted",
		subject: Address,
	},
	{
		name: "list_outside",
		text: "the heap walk found a free list's block outside the heap",
		subject: Address,
	},
	{
		name: "list_header",
		text: "the heap walk found a free list's block whose header is not 0",
		subject: Address,
	},
	{
		name: "list_class",
		text: "the heap walk found a free list's block in a page of another size class",
		subject: Address,
	},
	{
		name: "list_unswept",
		text: "the heap walk found a free list's block in a page not swept yet",
		subject: Address,
	},
	{
		name: "list_aligned",
		text: "the heap walk found a free list's block not at a multiple of its size",
		subject: Address,
	},
	{
		name: "list_count",
		text: "the heap walk found free lists holding fewer blocks than it counted free",
		subject: Whole,
	},
	{
		name: "run_outside",
		text: "the heap walk found a run of free pages outside the heap",
		subject: Page,
	},
	{
		name: "run_aligned",
		text: "the heap walk found a run of free pages not at a page's start",
		subject: Page,
	},
	{
		name: "run_empty",
		text: "the heap walk found a run of no free pages",
		subject: Page,
	},
	{
		name: "runs_long",
		text: "the heap walk found runs holding more pages than it counted free",
		subject: Page,
	},
	{
		name: "run_page_taken",
		text: "the heap walk found a run of free pages holding a page taken",
		subject: Page,
	},
	{
		name: "runs_count",
		text: "the heap walk found runs holding fewer pages than it counted free",
		subject: Whole,
	},
	{
		name: "item_kind",
		text: "the heap walk found an array's item that its element kind doesn't hold",
		subject: Block,
	},
	{
		name: "header_kind",
		text: "the heap walk found a block whose header holds no kind's code",
		subject: Block,
	},
	{
		name: "header_odd",
		text: "the heap walk found a block whose bytes asked are not a multiple of 8",
		subject: Block,
	},
	{
		name: "header_small",
		text: "the heap walk found a block whose bytes asked fit a smaller size class",
		subject: Block,
	},
	{
		name: "header_big",
		text: "the heap walk found a block whose bytes asked pass its block's size",
		subject: Block,
	},
	{
		name: "header_start",
		text: "the heap walk found a block the interior pointer search doesn't find",
		subject: Block,
	},
]

## The checks of each kind's pointer words (`Pointer`), for the record at
## `r9`: the word points into a block taken, of a kind it may hold, that
## the last collection marked if its page is not swept yet, and the length
## and capacity it is counted by fit the room it points at.
pointer_checks : List(HeapChecks.HeapCheck)
pointer_checks = {
	var $out = []
	for kind in HeapKinds.kinds {
		word = HeapKinds.kind_word(kind)
		for { at, name, allowed_kinds: _, counted } in HeapKinds.kind_layout(kind).trace.pointers {
			found = "the heap walk found a block of kind ${word}"
			whose = "${found} whose ${name} (its word ${at.to_str()})"
			passed = "${found} whose length (its word 0) passes its capacity (its word 8)"
			$out = $out.concat([
				{
					name: HeapChecks.pointer_check({ kind, at, what: "none" }),
					text: "${whose} points into no block taken",
					subject: Block,
				},
				{
					name: HeapChecks.pointer_check({ kind, at, what: "kind" }),
					text: "${whose} points into a block of a kind it can't hold",
					subject: Block,
				},
				{
					name: HeapChecks.pointer_check({ kind, at, what: "dead" }),
					text: "${whose} points into a block the last collection didn't mark",
					subject: Block,
				},
				{
					name: HeapChecks.pointer_check({ kind, at, what: "outside" }),
					text: "${whose} points outside the bytes its block was asked for",
					subject: Block,
				},
			])
			$out = match counted {
				Uncounted => $out
				LengthAndCapacity | LengthAndCapacityBytes =>
					$out.concat([
						{
							name: HeapChecks.pointer_check({ kind, at, what: "room" }),
							text: "${whose} leaves less room than its capacity (its word 8)",
							subject: Block,
						},
						{
							name: HeapChecks.pointer_check({ kind, at, what: "length" }),
							text: passed,
							subject: Block,
						},
					])
			}
		}
	}
	$out
}
