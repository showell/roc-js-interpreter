# Where formal modeling would pay in KavaScript

Jack Scully shared this analysis, which ChatGPT wrote after reading this repository's source, in the Roc Zulip thread [Using model checkers on the Roc compiler](https://roc.zulipchat.com/#narrow/channel/316715-contributing/topic/Using.20model.20checkers.20on.20the.20Roc.20compiler/with/644986167). It is kept here as it was written, with only its math delimiters changed so that GitHub renders them. These are proposed verification targets, not confirmed bugs.

---

I think the highest-value target for formal modeling in KavaScript is **the interaction between its semantic analyses, particularly ownership, mutation, control flow and contracts**. I would not start by formalizing the entire compiler or its machine-code generation.

The compiler establishes facts independently and then relies on those facts collectively during lowering. The most dangerous bugs are likely to occur where a fact established by one pass becomes invalid under behavior permitted by another.

## 1. Where I would expect to find bugs

| Area                             | Likely bug class                                                  | Formal modeling value |
| -------------------------------- | ----------------------------------------------------------------- | --------------------- |
| Ownership and aliasing           | Undetected sharing, use after transfer, escaped borrows           | Very high             |
| Contract verification            | Unsound preservation of facts across mutations                    | Very high             |
| Typed/untyped boundaries         | Invalid assumptions entering specialized code                     | Very high             |
| Control-flow joins               | Facts incorrectly retained across branches, loops or exceptions   | Very high             |
| Computational cost analysis      | Accepted programs exceeding their declared complexity             | High                  |
| Annotation-to-AST correspondence | Facts attached to the wrong expression or binding                 | Medium                |
| Native lowering                  | Semantic discrepancies between compiled and interpreted execution | Medium                |
| Parsing and syntax               | Incorrect acceptance or rejection                                 | Low                   |

This is a risk assessment based on the architecture, not a list of confirmed bugs.

## 2. Ownership: the strongest candidate for model checking

The ownership rules are effectively a **distributed state machine over bindings and heap objects**. Each variable can be owned, borrowed, mutably borrowed, transferred, or unrestricted. The compiler must maintain global consistency as these states evolve.

The fundamental invariant is not merely that a variable cannot be used after it has been transferred. It is that **no permitted execution can violate the exclusivity the compiler believes it has established**.

Consider these interactions:

- An owned object is transferred into a container.
- An element of that container is borrowed.
- A function mutates the container.
- A closure captures a reference.
- An exception interrupts an ownership transfer.
- Two control-flow paths merge with different ownership states.

Individually, these operations are manageable. Their composition produces a much larger state space.

I would model a small language with an explicit heap and an abstract ownership environment:

$$ H:\text{Address}\rightarrow\text{Value} $$

$$ \Gamma:\text{Binding}\rightarrow\text{OwnershipState} $$

Then establish a consistency relation between the two:

$$ H,\rho\models\Gamma $$

where $\rho$ is the concrete binding environment.

The central obligation is preservation:

$$ \frac{ H,\rho\models\Gamma \quad \Gamma\xrightarrow{s}\Gamma' \quad (H,\rho)\xrightarrow{s}(H',\rho') }{ H',\rho'\models\Gamma' } $$

A counterexample would identify a program for which the static ownership analysis accepts a transition that violates its concrete ownership assumptions.

**Maude would be particularly well suited to this experiment.** You can express both the static ownership transitions and concrete heap semantics as rewrite systems and search for reachable inconsistencies.

## 3. Contract verification interacting with mutation

I suspect this is the most subtle source of bugs.

KavaScript's contract verifier maintains interval and relational knowledge:

$$ \Gamma=\{0\leq x\leq100,\;x-y\leq5,\ldots\} $$

Every program operation must either preserve these facts or invalidate the relevant subset.

The difficult part is not deriving new facts. It is **forgetting exactly the facts that are no longer justified**.

For example, consider the following schematic program:

```
let x: i32 = 5;

function change() {
    x = -10;
}

function positive(n: i32): i32
    requires n >= 0
{
    return n;
}

change();
positive(x);
```

The contract checker must know that `change()` invalidates its knowledge about `x`.

Now introduce indirect mutation, object fields, aliases, closures, callbacks, loop-carried dependencies and captured variables. The invalidation problem rapidly becomes more complicated.

The appropriate formal property is **soundness of the abstract interpretation**:

$$ \operatorname{post}_s(\gamma(a)) \subseteq \gamma(F_s(a)) $$

Here:

- $a$ is an abstract state.
- $\gamma(a)$ denotes the concrete states represented by it.
- $F_s$ is the compiler's abstract transfer function.
- $\operatorname{post}_s$ is the concrete semantics of statement $s$.

I would test this property exhaustively over small programs and bounded integer domains before attempting a full mechanized proof.

This could expose incorrect handling of overflow, branch refinement, variable shadowing, function side effects and relational facts.

## 4. The interaction between independently established facts

The intersections are more promising verification targets than the individual analyses in isolation.

Suppose ownership analysis permits an operation because a reference is exclusively held. Typing analysis assumes that the object retains a particular representation. Contract analysis assumes that one of its properties satisfies a numerical bound.

A mutation can be perfectly legal from an ownership perspective while invalidating both the type and contract assumptions.

The architectural question is whether KavaScript has a sufficiently coherent account of **which operations invalidate which semantic facts**.

Because these analyses use independent representations, I would be particularly interested in formalizing their composition.

Rather than proving three independent soundness theorems against three independently defined semantics, I would define one concrete operational semantics and require all three analyses to be sound with respect to it.

## 5. Computational complexity: a different verification problem

The complexity checker is an especially interesting target because its assumptions are already known to be weaker than its intended guarantees.

For example:

```
function work(xs, ys)
    cost linear(xs.length)
{
    for (const x of xs) {
        for (const y of ys) {
            // work
        }
    }
}
```

The actual complexity is parameterized by two independent quantities:

$$ T(n,m)=O(nm) $$

The compiler uses a univariate cost domain and makes assumptions about how other sizes relate to the declared size.

A sound complexity checker needs to establish both:

$$ T(n,m)\in O(nm) $$

and the size relation necessary to reduce that expression to the claimed bound.

This suggests a **resource-aware operational semantics**, in which execution transitions consume abstract units of work.

$$ (s,\sigma,c)\rightarrow(s',\sigma',c+\Delta c) $$

You could then compare the compiler's abstract cost estimate with the actual cost of executions in the formal model.

I would expect this to expose weaknesses involving unbounded loop iteration counts, input-dependent collection growth, amortization, callback invocation counts and the cost of operations on independently sized inputs.

However, unlike ownership analysis, this might require changing the cost analysis architecture rather than merely correcting implementation bugs.

## 6. The experiment I would actually implement

I would build a small executable model in Maude and use it as a **counterexample generator for the real compiler**.

The initial modeled language would need only variables, integers, mutable records, references, ownership transfer, borrowing, conditionals, bounded loops and function calls.

I would not model JavaScript in its entirety. The objective would be to maximize the density of interactions between semantic features while minimizing the complexity of the formal model.

| Tool          | Role                                                         |
| ------------- | ------------------------------------------------------------ |
| Maude         | Executable semantics and counterexample search               |
| Lean          | Prove soundness of abstract transfer functions               |
| TLA+          | Explore ownership-state protocols and invariant preservation |
| Node.js       | Differential execution oracle                                |
| Kava compiler | Implementation under test                                    |

Maude would be my first choice, Lean second. TLA+ could work, but term rewriting is a more natural representation of programming-language syntax and operational semantics.

## 7. Why this adds value beyond the existing tests

KavaScript already has a relatively good differential testing architecture. But differential testing primarily answers:

> Did these two executions produce the same observable behavior?

Formal modeling can answer a stronger question:

> Is there any reachable execution in which a fact trusted by the compiler is false?

An ownership violation, for example, might produce entirely correct output under Node because Node's memory management tolerates the sharing. That same violation could invalidate an in-place reuse optimization in the native compiler.

The formal model can detect the invalid assumption even before an optimization exploits it.

**I would prioritize verifying the facts that authorize optimizations, rather than verifying the optimizations themselves.** Those facts form a comparatively small semantic interface, yet their correctness affects every backend and every optimization that consumes them.

I have not run a model or established any actual counterexamples against KavaScript. These are proposed verification targets, based on the source architecture we examined.
