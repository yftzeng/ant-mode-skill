# Measure: vet a number before you trust it

Read this before you report, compare or act on a number you measured: a speedup, a regression, a latency, a throughput, memory, an eval score, a cost labelled `measure`. Adapted from pstack's `benchmark-checklist` and `principle-explain-the-number` (MIT, (c) 2026 Lauren Tan and Cursor).

A number with no limiter, no run count and no spread looks exactly like a measured one. Each question below is answered from a run, not from reading the code.

## Before running

- Write the sentence you expect to ship ("export is 30% faster at p50 on the 60k-row dataset"). The questions test that sentence.
- Read the measurement script: what it times, what it counts, what it ignores.
- `uptime` and `nproc`. On a busy machine, interleave the sides so both see the same noise, and say so.

## The seven questions

1. **Why not double** -- name the limiter: the core, lock, disk, network, or the load generator itself. Take it from a profile or system counters in a run you do not report (profilers slow the work), then map it to source. A guess from reading code is not a limiter. If a change did not move the number, the limiter says why.
2. **Was it tuned** -- every side runs as production runs it: release build, production flags, pools, batching, caches as warm or cold as production sees them, same data and versions. One side on defaults compares configurations, not implementations; pick no winner from that run.
3. **Did it break limits** -- do the arithmetic against bandwidth, cores and the time the changed piece took. Removing a piece that takes 10% of the run makes it at most about 11% faster. A result past a limit measured a cache, a no-op or a bug.
4. **Did it error** -- count failures and non-success responses, and check outputs are correct, not just present. Rejections are fast; timeouts and retries are slow. If the script does not count errors, add the count.
5. **Does it reproduce** -- at least 5 runs per side, alternating A, B, A, B so warm-up and drift favour neither. Report the median and range. A gap smaller than run-to-run variation is no measurable difference. For pass/fail evals, use the confidence interval and a paired test, not two point estimates.
6. **Does it matter end to end** -- next to a micro result, measure the path a user waits on with realistic sizes and concurrency, and give the micro result as a share of it. A helper at 1% of a request can make the request at most 1% faster.
7. **Did the work happen** -- confirm it ran inside the timed region: the request reached the server, the rows were written, the result was used. Generators nobody iterates, promises nobody awaits, results a JIT discards and timeouts all produce numbers for work that never ran.

For an eval, ask the same of the trials: did every run do the task, does the gap hold across trials and models, does the scenario matter.

## Report

- Lead with the verdict: faster, slower, no measurable difference, or inconclusive.
- Give the number with its unit, the run count, the range and the limiter: "p50 41 ms -> 33 ms, median of 7 runs per side, range 32-35 ms after, bound by JSON parsing on one core."
- Say inconclusive, and name the gap, when you cannot name the limiter, a side ran untuned, or questions 4 and 7 were not checked.
- Write the measurement procedure next to the number. A count is only as good as its boundary: "35 handlers" invites no question, "warnings in lines 9-30 of each handler" does.
- A quick ballpark the user asked for may be one run: still check 4 and 7, and say it is one run. A choice between options is never a ballpark.

## One metric over many rounds

Sustained work against one number (an eval score, a latency budget, a memory peak) is a loop, not a fix. Adapted from pstack's hillclimb playbook.

- **Pick the case and the stop rule first.** A case that reproduces the complaint, one metric, the direction that counts as better, and a stop rule that pairs a target with a minimum number of rounds, so one lucky round cannot end the run. The stop rule is never relaxed to be met.
- **Prove the harness, then freeze it.** It must tell the target case from easier ones; if it cannot, change the workload or the metric, not the code. It prints its error count and its work count, so every round answers questions 4 and 7 for free. Once frozen it is one command, sampled enough to clear the noise (median of N). Record the baseline and a green gate before the first change.
- **One hypothesis per round**, naming a mechanism ("defer X off the boot path because it blocks first paint"), not "try caching". Measure before and after with the frozen harness and run the gate. Keep it only when the metric moves past the noise and the gate stays green; otherwise it is reverted in full. Never stack untested changes.
- **Log every round**, kept or reverted, as a line of `.ant/work/<change>/attempts.tsv` with the columns hypothesis, change, before, after, delta, verdict. Read it before each round. One commit per kept round.
- **Past the first plateau**: after several reverts in a row, change the category of hypothesis or re-read the source before concluding. Correctness and simplicity outrank the number: revert a win that breaks behaviour, keep a simplification that holds it.
- **Report** the metric and target, baseline to final with the delta, rounds run (kept and reverted), each kept change in one line, the attempts.tsv path, and the next idea you would try.
