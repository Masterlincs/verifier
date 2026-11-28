# Big O Speedrun verifier

This repository runs public Lean proof checks on a fresh GitHub-hosted VM.
A maintainer starts **Verify a Lean proof** from the Actions tab. The workflow
uploads full logs and a JSON receipt, including failed and incomplete checks.
No leaderboard file is changed by a run.

## Start a run

The workflow has five inputs:

| Input | Meaning |
|---|---|
| `repo_url` | Public `https://github.com/OWNER/REPO` submission URL |
| `commit` | Complete 40-digit commit SHA; branch names are rejected |
| `challenge_file` | Registered statement file in **this verifier repository** |
| `theorem_names` | Comma-separated names allowed by that statement's profile |
| `lean_toolchain` | Toolchain pinned by the reviewed profile |

The first profile is `challenges/dft/UniformFourier233.lean`, Lean 4.34.1.
It checks `OAI.PowerSaving.transform_mainY` and
`OAI.PowerSaving.convolution_mainY` at saving `7547360/10^10`.
The dispatch defaults pin Chafik Boukhalfa's (`chafreaky`) [PR #2](https://github.com/jacobalansussman/wht-power-saving-lean/pull/2)
head `837dc3130adc79f7b7ab4ddd56c15576bbd766b0`, observed 2026-10-10.
A new challenge or toolchain requires a reviewed repository change.

## Patched lean4export

`profiles/tools.json` pins lean4export `076e8e5` plus two patches, each pinned by sha256 in
`lean4export_patches` and applied in order with `git apply --check` first:

- `patches/lean4export-pr52-natlit-print.patch`: [lean4export PR #52](https://github.com/leanprover/lean4export/pull/52)
  by lordwilsonDev as is (upstream head `21deacbe`). `Nat.repr` prints a natural number one digit at a time,
  which is quadratic; the PR prints by divide and conquer, byte for byte the same output.
- `patches/lean4export-natlit-parse.patch`: [lean4export PR #60](https://github.com/leanprover/lean4export/pull/60),
  the parse side of #52 (our PR). Comparator parses the export with `String.toNat?`, also quadratic;
  `parseDecNat?` gives the same result on every string.

Why: verifier#187 has natVal literals of 1.9 M digits. Without the patches, its export did not end in 5 h 14 min
(about 810 s per literal); with them, the export took 19-28 min and the full Lean check passed in 3 h 13 min
(task b1457f08, Measurements 1b-1d, 2026-11-11/12). After `build-comparator`, setup builds
`tests/lean/NatTest.lean` against a copy of the patched source and runs it (`nattest`): both functions must equal
Lean's own on edge cases, values next to powers of ten and random digit strings, and a 1.9 M-digit value must
print and parse in at most 60 s each. A failure stops setup before any submission code. Other tool files keep
unpatched lean4export. When upstream merges both PRs, move the pin past them and delete the patches, the
`lean4export_patches` entry and the self-test.

## What the workflow checks

1. Fetch the pinned submission without running its scripts or Lake file.
2. Build pinned Comparator, exporter, nanoda, and landrun tools. Fetch the
   pinned Mathlib cache in a separate trusted setup step.
3. Copy regular Lean source files into a fresh project with our Lake config.
   Comparator first builds and exports our trusted challenge. Its solution
   build then compiles dependency chains from source, one new module at a time.
4. Compare the solution statement and its dependencies with our challenge,
   check permitted axioms, and replay the proof in Lean's kernel.
5. Run `#print axioms` for each target. Run Comparator again with nanoda enabled;
   that pass also repeats Lean's kernel check.
6. Upload `receipt.json`, source/tool hashes, per-stage logs, times, and
   sampled cgroup memory peaks (with and without page cache) as `verifier-receipt-and-logs-…`.

The receipt reports each theorem and kernel separately. The theorems in one
request share a proof closure, so their time and memory measurements are shared.
A complete pass requires both kernels and the axiom audit. A failed workflow
can still contain a completed Lean-kernel pass; read the per-kernel receipt.
A timeout or resource limit gives no mathematical verdict.

The trusted DFT statement is based on our saved OpenAI challenge, not the
submission's challenge. It covers every positive length and every complex
input in the same exact scalar/index RAM, including root-order selection,
supplied canonical root, preparation cost, and polynomial integer/work bounds.
It is an operation-count theorem, not a bit-complexity claim.

## Isolation and resource limits

- `permissions: contents: read`; checkout does not retain credentials. The
  workflow uses no repository secrets and no Actions cache upload/save action.
- A new VM runs each job. Network access is used only for public source fetches
  and trusted tool/dependency setup. No submission code runs during setup.
  Setup loads Ubuntu's packaged `bwrap-userns-restrict` AppArmor profile so
  bubblewrap can create its namespaces; global userns restrictions stay enabled.
- Submission compilation, export, kernel checks, and audit run in a bwrap
  namespace with no network, a private process namespace, and an empty
  environment except for explicit tool paths. Comparator also retains landrun
  and its AF_UNIX restriction. Missing isolation causes a failure.
- Only public system executables/libraries, the toolchain/tools, the fixed
  dependency cache, staged sources, and trusted control files are readable.
  Only the run's build directory and temporary directory are writable.
  The workflow checkout, credentials, host process tree, receipts, and cache
  are outside the submission's writable namespace.
- Submission Lake files, hooks, generators, submodules and compiled objects are
  not used. The trusted challenge imports only fixed Mathlib. Its compiled
  outputs are removed inside the sandbox before each Comparator call so an
  earlier submission build cannot replace the statement used for comparison.
- One workflow runs at a time. New modules compile in dependency order using
  four Lean threads, nice 10, a 4-CPU quota and a 14 GiB RAM cgroup maximum. Builds and the Lean
  check of a one-job run have no swap, so an oom-kill during a build still restarts it with fewer Lake
  workers. The nanoda phase, and the Lean check of a split run (its build is done in job 1), get 16 GiB of
  swap on the disposable VM: Comparator retains its parsed proof while the external kernel runs, and the
  builtin replay of one large declaration can pass the 14 GiB cap (verifier#187: one declaration took
  Comparator to 11.6 GB, unit peak 13.2 GB, 0.3 GB swap used). The swap file is on the runner's /mnt disk
  when it has room, else on the work disk, outside the submission mounts; receipts record sampled swap
  use separately. This uses the standard free public runner.
  There is no soft memory limit that would force prolonged reclaim.
- **nanoda threads** (task be5e47b3). The pinned Comparators of `profiles/tools.json` (`d03acab`) and
  `profiles/tools-v4.35.0.json` (`e3dcf30`) write `"num_threads": 4` into the nanoda config; the patch
  `patches/comparator-nanoda-threads.patch` (key `comparator_nanoda_patches`, applied in setup) reads
  `COMPARATOR_NANODA_THREADS` (1, 2 or 3; anything else keeps 4) and prints `nanoda kernel num_threads: N`, so the
  receipt's `nanoda.log` shows it. `inside.py` sets the variable only from `control/nanoda-threads.txt`, which the
  controller writes (1 to 4, any other content stops the check). After an `oom-kill` of the nanoda check with the build
  finished, the check starts again in a new unit with 2, then 1 threads (`NANODA_THREADS`), if the time left is at least the
  wall time of the killed attempt: each attempt repeats the export and the Lean replay, and a retry that cannot end would
  hold the queue lease to the deadline. A submission cannot set the count. The profile key `nanoda_threads_start`
  (4, 2 or 1, a reviewed file) starts lower, for a maintainer smoke run or a board whose nanoda keeps being killed.
  `dft` starts at 2 (task bfb78433): on the verifier#208 proof, a test_only rerun (run 46169957487) peaked at 13.86 GB
  without page cache (92% of the cap) from 4 threads and at 9.46 GB (63%) from 2 threads; nanoda took 122 and 134 min.
  `nanoda.attempts` records `nanoda_threads` of each attempt; the receipt has the last as `nanoda_threads`. A nanoda unit that
  dies of memory or time is still incomplete, which never stops Lean Verified. The pins of `anthropic-tools.json` and
  `tools-v4.33.0-rc2.json` (3SUM, prime gaps, APSP, average sensitivity) write no `num_threads`, so nanoda already runs
  one worker there. A chain runs no nanoda.
- **nanoda stack** (verifier#226). nanoda runs each checking worker with `stack_size_bytes` from its config (32 MiB by
  default), so `RUST_MIN_STACK` and `ulimit -s` do not change it. The same patch reads `COMPARATOR_NANODA_STACK_MIB`
  (256, 1024 or 4096; anything else keeps 32 MiB), writes it into the nanoda config and prints
  `nanoda kernel stack_size_bytes: N`. `inside.py` sets the variable only from `control/nanoda-stack.txt` (256, 1024 or
  4096; any other content stops the check), which the controller writes. Every nanoda check starts at 256 MiB. After a
  stack overflow (Rust's "has overflowed its stack" abort, then Comparator's `nanoda exited with 134`) the check starts
  again with 1024, then 4096 MiB and the same thread count, under the same time rule as the thread retry; an oom-kill
  after that keeps the larger stack and takes fewer threads. `nanoda.attempts` records `nanoda_stack_mib`; the receipt has
  the last as `nanoda_stack_mib`. A forged overflow line in proof output only costs one more attempt: no result reads it.
- The job timeout is **350 minutes**. Verification stops at a 335-minute total
  deadline, leaving time to save artifacts. Tool setup has a 45-minute limit.
  The controller also stops a check if free disk falls below 1 GiB.
- Setup removes only known preinstalled SDK folders on the disposable runner
  to make room for Lean and Mathlib. It does not reuse proof objects or publish
  cache entries from an untrusted build.

## Split build for large proofs

A profile with `"runner": "github-split"` runs in two hosted jobs of one
workflow run. Today `3sum`, `directed-sssp` and `dft` have it (and `prime-gaps`). DFT runs split since task 8e55f343: verifier#208 (run 45012852925) built 771 chain targets one after the other in one job, 259 minutes (median 17.6 s per target, shortest 1.3 s: the cost is compile time, not Lake start-up), and the 335-minute deadline killed the Lean unit before the export and the kernel replay. Directed shortest paths run split since task 4be721f7: in one job the Comparator unit built the pinned fork (`Frontier`, about 2,000 Lake jobs) inside the 14 GiB unit and peaked at 14.2 GB (94%) for 54-62 min; split (branch test, run 44929651659) the build job takes 26 min and the Lean check job peaks at 3.0 GB for 8 min. Catalan opened on 2026-10-27, after
the maintainer smoke below passed (run 40497685416, issue #68). 3SUM issues run split
since 2026-11-02: issue #99 compiled one module at a time for 5 h 16 min in one job
and ran out of time (run 41393097953). Each job has the 350-minute job timeout and its
own 335-minute deadline from its own `prepare`. Both issue jobs set `BOS_SPLIT`
from the matrix entry; their unit-test steps clear it, and the suite also passes with
`BOS_SPLIT=true` (rerun 41494392206 of #99 failed there). The PR route has no
build job and never splits: a 3SUM PR runs as one job, as before, and keeps the chain build. The chain targets build one after the other, so a PR tree
is bounded by its compile seconds plus its kernel and nanoda seconds, not by a count. The PR file limit (500 files)
keeps a tree under a third of #208 (1,551 files). Measured: PR #209 (`dft`, 42 files, 16 chain targets, run
45079620824) took 2,436 s in one job: the Lean unit 1,394 s (chain targets 747 s) and nanoda 820 s, peaks 4.5 GB and
9.5 GB. A PR that does not fit the 335-minute deadline stays open with `verification-needs-review`; no verdict is lost.
Add a build job to the PR route only when a real PR times out. A Catalan PR starts no job
(the PR route admits only `dft`, `3sum` and `apsp` folders).

1. Job `build` (`contents: read`, `issues: read`, no secrets) runs the same
   gate, tests, `prepare` and `setup`. Then `verifier.py build` runs one
   parallel `lake build <solution module>` with the real Lake (not the chain
   shim) in the same bwrap sandbox, in the unit `bos-verifier-build`. The unit
   has the same caps as the checks and no swap. It stops 15 minutes before the
   deadline. A failed or partial build does not stop the job. The receipt
   records the exit code, the unit result and the sampled peak memory.
   Lake builds 4 modules at once (`LEAN_NUM_THREADS=4` for Lake), or the profile's
   `lake_workers_start` (Catalan: 1; on verifier#187 the 4, 3 and 2 attempts cost 85 min, darkhipo). After an
   `oom-kill`, the build continues in a new unit with 3, then 2, then 1
   modules at once, until it stops for another reason or the deadline comes.
   Lake keeps each finished module. The receipt records each attempt
   (`build.attempts`), and `build.log` holds all of them (verifier#182).
   Job 2 uses the same rule when its Lean or nanoda check continues the build:
   the shim reads the count from `control/lake-workers.txt`, which the
   verifier writes before each check. The first check starts at the count of
   job 1's last attempt, and the nanoda check at that of the Lean check. After
   an `oom-kill` before the shim reports each chain done (`exit=0`), the check
   starts again in a new unit with the next count, inside the job's deadline.
   The check record keeps each attempt (`attempts`), and its outcome comes
   from the last attempt only.
2. `verifier.py pack` (trusted, rule S2) runs after the unit has stopped. It
   walks `.lake/build` with `lstat` and never follows a symlink. It keeps only
   the allow-list below (regular files with one link, and directories) and
   records the count and the first 20 names of the other paths. It refuses more
   than 40 GiB of file bytes (`BUILD_MAX_RAW_BYTES`) or 200,000 members. It writes a sorted tar with fixed owners and
   modes and the real mtimes, to the nanosecond, as a stream into `zstd -3 -T4`
   (`build.tar.zst`; Lead, 2026-11-11: `ir/` travels in the pack, and the generated C
   compresses about 36 times). It refuses a compressed file over 8 GiB (`BUILD_MAX_BYTES`).
   The job uploads that file, never the raw folder, as `verifier-build-<run>-<attempt>-<issue>` (1 day). Its
   sha256 is the job output `build_sha256`. That hash covers only `build.tar.zst`.
   `build.json` and `build.log` are data from a trusted step of the same run, and they go
   to the receipt as data only. They are pinned too (Lead, 2026-11-14): `build.json` holds
   the sha256 of `build.log`, and the sha256 of `build.json` is the job output
   `build_record_sha256`. `unpack` refuses a mismatch of either file before it reads them.
3. Job `verify` has `needs: build`. Its gate also stops (claimed only) when
   job 1's gate said `false`. Its `if:` uses `!cancelled()`, because
   GitHub skips a job whose needed job was skipped unless a status function is
   used. So a run without split works as before. After `setup`, a split run
   downloads the tar and runs `verifier.py unpack` (trusted, rule S1). The build
   job must have succeeded, the file must be at most 8 GiB, and `BOS_BUILD_SHA256` must equal its
   sha256. Unpack then decompresses it to a tar on the work disk and stops when the output passes
   the raw cap plus the tar headers (a decompression bomb cannot fill the disk). It checks every member before it writes a file. Only regular files
   and directories with relative UTF-8 names in the allow-list are permitted.
   One other member refuses the whole archive. A source root may not have the
   name of an entry in the toolchain's `lib/lean`. Unpack writes into the empty
   build folder from `prepare`, with `O_EXCL` and `O_NOFOLLOW`, and sets the
   mtimes. If unpack fails, no check runs, and the receipt ends as
   `setup_failed`. The report job runs as before.
4. In a split run (`BOS_SPLIT`), `prepare` writes one chain target, the solution module.
   So Comparator's solution build is one Lake call through the shim. It finds
   the restored files up to date, or rebuilds at the submission's own time cost.
   The kernel checks, the audit and the nanoda pass do not change. Nanoda gets
   the time that is left. For Catalan it can end incomplete (time or memory limit);
   that does not prevent Lean Verified.

The allow-list (`verifier.build_allowed`, one function for pack and unpack),
for each source root R of the profile and its solution dependencies:
`lib/lean/R.<ext>`, `lib/lean/R/…`, `ir/R.<ext>` and `ir/R/…`. Nothing else:
no `VerifierChallenge*`, no `VerifierAudit*`, no `Mathlib/…`, no other folder.
A source root cannot be `Init`, `Std`, `Lean`, `Lake` or `Verifier*`.
The pack never holds a `*.setup.json` file. Lake writes it as the input of a
`lean` call and writes it again at each rebuild. The up-to-date check does not
read it (Lake v4.34.1 and v4.33.1, `Module.buildLean`). It holds the absolute path of each
transitive import. In the 3-SAT smoke (run 43624031679) these files were 21.2 GB
of the 25.1 GB pack, and the export job had 8.2 GB of free disk.

### Why the restore is safe: the LEAN_PATH order

In one job, Comparator builds and exports the challenge before submission code
runs. In job 2, the restored files are there before the challenge build. Lake
source at Lean v4.34.1 and v4.33.1 (the same lines in both tags):

- `src/lake/Lake/Config/Workspace.lean:356-357`: `leanPath` is
  `packages.foldl (fun dirs pkg => pkg.leanLibDir :: dirs) []`. The root package
  is `packages[0]` (line 105; `Load/Workspace.lean:37` makes it with index 0).
  So the root's `.lake/build/lib/lean` comes after every dependency package's
  lib folder.
- `Workspace.lean:391-392` and `:422`: `lake env` sets `LEAN_PATH` to
  `leanPath ++ lakeEnv.leanPath`. `Config/Env.lean:255` puts Lake's `libDir`
  first in `lakeEnv.leanPath`. For the toolchain's own Lake,
  `Config/InstallPath.lean:195-199` (`LakeInstall.ofLean`, used at :423-427)
  sets it to the toolchain's `lib/lean`. So the root's lib folder comes before the
  toolchain's lib folder (`Init`, `Std`, `Lean`, `Lake`).
- `src/Lean/Util/Path.lean:61-64` (`SearchPath.findWithExt`) takes the first
  entry that has a folder or `.olean` file named after the first component of
  the module name. `findOLean` (line 117) uses it and does not check that the
  module file exists. `Path.lean:102` and `:109` put `LEAN_PATH` before the
  built-in toolchain path.

So files in the root build folder cannot shadow Mathlib or another dependency
package. They can shadow the toolchain's own modules: a `lib/lean/Init/` folder
there would replace `Init` for every later Lean process. Rule S1 is the reason
that the split is safe: job 2 restores only the solution's own roots, and a
root cannot be `Init`, `Std`, `Lean`, `Lake` or `Verifier*`. The challenge
imports only Mathlib. Before it restores a file, unpack runs `lake env printenv
LEAN_PATH` in the sandbox (our Lake config only, no submission code) and saves
the result as `lean_path` in the receipt, so each split run records the order.

Shared libraries: `lake env` also sets `LD_LIBRARY_PATH`
(`Workspace.lean:372-373`, `:409-410`, `:431`; `Package.lean:374-375`;
`InstallPath.lean:160-164`). The order is the toolchain's `lib/lean` and `lib`,
then each package's `.lake/build/lib` (the root first), then the initial value.
The root folder comes after the toolchain, but the Linux loader reads
`LD_LIBRARY_PATH` before `/etc/ld.so.cache` and the system folders. So a
library that the toolchain does not ship, for example `libc.so.6`, in the root
`.lake/build/lib` would load in each later process that `lake env` starts. S1
also keeps shared libraries out of those folders: it restores nothing directly
in `lib/` or `lib/lean/`.

Note on the existing single-job path (not changed here): the nanoda pass and
the axiom audit start after the submission build of the same job. So their
processes can load a planted library or a shadowed `Init`. The Lean pass verdict
is not affected: Comparator exports the challenge before the solution build,
and it checks the axioms and replays the kernel in its own process, which
started before the build. The same applies to job 2 when its one Lake call
rebuilds a module.

### Catalan smoke (maintainers only)

A `test_only` artifact makes the site exclude the claim of its issue, so the
smoke must never run on another person's issue. A maintainer opens a test
issue with the form of `smoke.CATALAN_FIXTURE`: problem `catalan`, the fixture
repository URL, commit `a3d48494df743e8dbf2dd5acb70dbe27759069e0`, bound
`1091`, and the label `test` (a label needs triage rights). Then dispatch
**Verify direct submissions** with `smoke_route: issue` and that issue number.
Dispatch refuses an issue without the label, and an issue whose author is not
the user who dispatches the run (`GITHUB_ACTOR`). It does not check the author
association: the job token sees a private organization member as
`CONTRIBUTOR` (issue #68, 2026-10-27). The acknowledgement pass
and the scan skip issues with the label `test`, so only the dispatch runs a test
issue. The run is `test_only` and never imported. It posts no result comment,
no Lean checkpoint comment and no label. Read the artifacts.

The smoke of 2026-10-27 (verifier 6032768): job 1 built in 6178 s with a peak of
9.79 GB and packed 23,792 files (2.94 GB, 0 skipped). In job 2, the Lean kernel
and the axiom audit ended 142 minutes after `prepare`, so 178 minutes of the
320-minute deadline were left for nanoda.

### Subset Sum smoke (maintainers only)

Subset Sum opens only after this smoke passes (`submissions.CLOSED`). It runs
the same way as the Catalan smoke, on one job (no split build). A maintainer
opens a test issue with the form of `smoke.SS_FIXTURE`: problem `subset-sum`,
repository URL `https://github.com/darkhipo/subset-sum-mitm`, commit
`8b105f01848fc0e370abfa3a23ed5c3de463f321`, bound `3/4`, and the label `test`.
Then dispatch **Verify direct submissions** with `smoke_route: issue` and that
issue number. The run clones the repository of the author (verifier issue
#94); do not copy its files into a `bigospeedrun` repository, because it has
no license. It posts nothing. Read the artifacts.

### Snaky statement-mismatch runs (maintainers only)

Snaky opened on 2026-11-03 after these runs and the Snaky smoke with a real proof
(issue #113, run 41548037272). They run the same way as the Subset Sum smoke, one test
issue per entry of `smoke.SNAKY_MUTATIONS`, on the repository
`https://github.com/bigospeedrun/verifier-smoke-snaky` (our own files; the
proofs are `sorry`). Every run must be refused. Comparator compares the
statement before it checks axioms, so:

- the control (commit `c89f809`, bound `20`: an exact statement copy) must fail
  on the axiom check (`sorryAx`), not on the statement;
- each other entry must end with the Lean reason `statement_mismatch`: the
  bound `19` for the theorem about 20 (`c89f809`), one Snaky cell moved
  (`eca2430`), one symmetry dropped (`73041ba`), the freshness condition removed
  (`299e232`), and Breaker's reply legality for `k < N` (`9ddfaee`).

Comparator refuses a changed theorem type with "Challenge and solution theorem
statement do not match", and a changed definition that the theorem uses with
"Const does not match between challenge and target '<name>'". Both are the
compare step, and both give the reason `statement_mismatch` (a changed
definition also has `mismatch: definition`). The runs of 2026-11-02 were made
before the second message had this reason: their receipts say
`ambiguous_failure`, so read their `lean.log` (Lead, 2026-11-02: those runs are
accepted from the log line).

They post nothing. Read the receipts.

The Snaky smoke itself must pass: a test issue with the form of
`smoke.SNAKY_FIXTURE` (problem `snaky`, repository
`https://github.com/darkhipo/snaky-twenty`, commit
`f6248dc39a05a6c5665240d860d2dbb95db707d9`, bound `20`, label `test`). The run
clones the author's repository (verifier issue #106, Apache-2.0). It posts
nothing. Read the artifacts, and check the log for `autoImplicit` errors (the
profile builds with `autoImplicit = false`).

### Heilbronn triangle runs (maintainers only)

Heilbronn opened on 2026-11-03 after these runs (smoke: issue #123, run
41571110767), all on our own
repository `https://github.com/bigospeedrun/verifier-smoke-heilbronn`, one test
issue per entry, as for Snaky:

- the smoke (`smoke.HB_FIXTURE`, commit `42a4e7a`, bound `0`) must pass: the
  classical saving from `bound_zero` of `challenges/heilbronn-triangle/Validation.lean`.
  The public form refuses `0` (`submissions.ZERO_REFUSED`); only this pinned
  smoke reads it, and its result is `test_only` and never imported;
- the control (`c471bc6`, bound `1/50893237`, an exact statement copy and
  `sorry`) must fail on the axiom check (`sorryAx`);
- each mutation (`smoke.HB_MUTATIONS`) must end with the Lean reason
  `statement_mismatch`: the bound `1/50893238` for the theorem about
  `1/50893237` (`c471bc6`), the area divided by 3 (`c869f25`), the square
  `[0,1] x [0,2]` (`27734ae`), the condition `0 < c` removed (`6c77d88`), and the
  distinctness `q ≠ r` removed (`9a86923`).

They post nothing. Read the receipts.

### Prime gaps runs (maintainers only)

Prime gaps opened on 2026-11-07 after these runs (smoke: issue #172, run
42305726764 at verifier 2d44726), all on our own repository
`https://github.com/bigospeedrun/verifier-smoke-prime-gaps` (darkhipo's
`prime-gaps-246-lean` at `ac0eb01b` under `Submission/`, with only the imports
renamed), one test issue per entry, as for Snaky:

- the smoke (`smoke.PG_FIXTURE`, commit `abc6a6e`, bound `246`) must pass. It
  passed as a split run: build job 34 minutes, Lean 890 s (peak 6.6 GB), nanoda
  1211 s. Its first run (42301733703 at 18158dd) failed to build LeanArchitect,
  which needs Lean's default `autoImplicit = true` (fixed in 2d44726);
- the control (`1b31b82`, bound `246`, an exact statement copy and `sorry`)
  must fail on the axiom check (`sorryAx`);
- each mutation (`smoke.PG_MUTATIONS`) must end with the Lean reason
  `statement_mismatch`: the bound `245` for the theorem about `246` (`1b31b82`),
  `<` for `≤` (`ff005c1`), `∀ᶠ` for `∃ᶠ` (`f707281`), `m + 2` for `m + 1`
  (`ce76e48`), and `Prime` for `Nat.Prime` (`de38d4d`).

They post nothing. Read the receipts.

### 3-SAT runs (maintainers only)

3-SAT stayed closed (`submissions.CLOSED`) until these runs passed, all on our own
repository `https://github.com/bigospeedrun/verifier-smoke-3sat` (OpenAI's
`exact_count_and_sat` at openai/math `7ef5c0cc`: 3091 byte copies under `OAI/`,
with our bridge under `Submission/`), one test issue per entry, as for Snaky.
The profile runs on the check chain (`runner` `github-chain`):

- the smoke (`smoke.SAT_FIXTURE`, commit `f76c997`, bound `1/2`) must pass. Its
  run is also the memory measurement of the chain on free runners. On Nil's
  desktop (2026-11-14) one Lean process took up to 9.5 GiB (resident) to
  build the largest OpenAI module (`SqrtLogSpace.HighQuerySetup`); six modules
  took more than 7.5 GiB each. A build with `LEAN_NUM_THREADS=8` was killed at
  its 15 GB memory limit; with 3 it finished;
- the control (`a11e206`, bound `1/2`, the statement over a copy of OpenAI's
  definitions and `sorry`) must fail on the axiom check (`sorryAx`);
- each mutation with `sorry` (`smoke.SAT_MUTATIONS`) must be refused: the
  bound `3/5` for the theorem about `1/2` (`a11e206`), width 2 for 3
  (`e92f108`), `→` for `↔` in the verdict (`2639f4c`), one machine per `ε`
  (`1872c8e`), and `∀` for `∃` in OpenAI's `Clause.eval` (`667994f`). On the
  chain the axiom audit runs before Comparator's compare, so these stop on
  `sorryAx` and do not reach the compare;
- each mutation without `sorry` must end with the Lean reason
  `statement_mismatch`: `SolvedInTime` redefined as `True` (`523fb6e`), and
  `Race.bound` that states `True` (`22c4657`).

They post nothing. Read the receipts.

3-SAT opened on 2026-11-15, on verifier `1c83d79` and `90989c8`: the smoke
passed (#195, run 43624031679: Lean kernel check in 5 segments, standard
axioms); the control and m1-m5 were refused at the axiom audit on `sorryAx`
(#196-#201, runs 43647680751, 43648774339, 43649844999, 43650818185,
43651996260, 43652807015); m6 and m7 were refused at the compare with
`statement_mismatch` (#202, run 43653959573; #203, run 43654809086).

### Known limits

- The Lean checkpoint watcher (`live_publish.watch`, 330 minutes) cannot see the
  Lean checkpoint of a split run, which comes about 6-7 hours after the start.
  So only the final report posts. At its deadline the watcher ends without an
  error (task 66e344fc). It does not wait for an issue on a check chain: a chain
  uploads no Lean checkpoint, so only the final report posts for it too.
- The queue lease is held for the whole split run: `queue_lease.acquire` has no
  time limit, and the run takes up to about 2 x 350 minutes.
- Nanoda can end incomplete (time or memory limit); that does not prevent Lean
  Verified. Comparator replays the proof again in the nanoda pass. In the smoke,
  nanoda passed in 9164 s with a peak of 11.69 GB of the 14 GiB limit, and 25
  minutes of the deadline were left.

GitHub's [runner reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)
lists the public standard Linux runner as **4 vCPU, 16 GB RAM and 14 GB SSD**, checked
2026-10-10. These are the documented standard-runner specifications; receipts
record the run's measured usage. A proof can exceed those resources.

Every job pins `runs-on: ubuntu-24.04`, never `ubuntu-latest` (2026-11-14, verifier #195:
`ubuntu-latest` became Ubuntu 26.04 with AppArmor 5, where
`/usr/share/apparmor/extra-profiles/bwrap-userns-restrict` is missing, and setup failed).
`verifier.py setup` checks the image first (`/etc/os-release` must say Ubuntu 24.04) and
the bwrap profile file before it loads it. On another image, setup stops with the reason
"unsupported runner image" before any submission file is built: the run fails closed, and
the issue stays open as a setup failure that a maintainer looks at. A port to 26.04 is a
separate reviewed change.

## Check chain for proofs that need more than one job

A profile with `"runner": "github-chain"` runs as a chain of hosted jobs in one workflow
run (task b1457f08): `build1`..`build4`, `export`, `check1`..`check4` and `final`
(`.github/workflows/submission-check.yml`, `scripts/chain.py`). `3sat` uses it since 2026-11-15 and `catalan` since task 135cf916 (2026-11-21; before, Catalan ran split: 1 of 8 runs from 2026-11-03 to 2026-11-14 ended Lean Verified (#187, run 43148643813: the Lean kernel passed, nanoda was OOM-killed); the other 7 ended with build OOM-kills at 4, 3 and 2 Lake workers or Lean kernel timeouts at 320 min). The Catalan profile has `lake_workers_start` 1 and `chain` 4 build jobs, 4 check jobs, 30 hours and `segment_parts` 5, as 3-SAT.
It is for proofs whose build, or whose kernel check, does not fit one 350-minute job
(verifier#182: about 14 h of single-stream build left; the OpenAI 3-SAT proof: 3,091
modules, 23 GB of build output). Every job is a standard free `ubuntu-24.04` runner with
read-only permissions, the 14 GiB unit cap and its own 335-minute deadline from its own
`prepare`. Each job runs its own `prepare` and `setup` (about 5 minutes) before any
submission file is built or loaded, so no tool comes from a job where submission code ran.

- **Build jobs.** `build1` gates like a split run's build job. Each later build job
  restores the pack of the job before it (`unpack`, the pin is that job's `build_sha256`
  output), continues the Lake build from the Lake worker count of the last attempt before it,
  and packs again. Lake keeps each finished module, so a job loses at most the modules
  that were in progress at its deadline. A job starts the next one only when its build
  reached the deadline (or the deadline cut the out-of-memory back-off), it made a new
  pack, and the caps allow it.
- **Export job.** It gates again (as a split run's check job). Before any submission build
  file is on the machine (the build folder is the empty one from `prepare`), it runs
  Comparator `--bos-export-challenge` in its own unit: the challenge build (it imports only
  Mathlib) and export, written to a file in the sandbox `/tmp`. The controller moves that
  file to `control/export` (read-only in every later unit) and empties the build folder and
  `/tmp` (Lead, 2026-11-14: a submission must not be able to change the challenge export).
  Then it restores the pack of the build job that says `done` (`chain.py pick`: the build
  jobs that ran are `build1`..`buildK` in order, and only the last one is done) and runs
  `--bos-export-solution`: the solution build (Lake finds it up to date) and export. No
  comparison and no kernel runs in these units. The controller moves the solution file to
  `control/export` and empties `/tmp` before the axiom audit unit starts: the audit imports
  the submission modules, so submission code (an `initialize` block) runs in it, and it must
  not be able to change the export (Integrations F1, 2026-11-14). Then the audit runs as usual.
  The controller compresses both files (`zstd -3`) and
  uploads them; the sha256 of each compressed file is a job output. The tools in every unit
  are read-only (`--ro-bind`); the sandbox can write only the build folder and `/tmp`.
- **Segments.** The export job and each check job run one segment of the kernel check:
  Comparator `--bos-check` (patches/comparator-segmented-check.patch, in
  `profiles/tools-chain.json`) in a new unit with a new empty `/tmp`. No Lake, no build and
  no submission code runs in it. The segment at 0 parses both files and runs Comparator's
  statement and axiom checks (`compareAt`, `checkAxioms`) first, so the bytes that it
  compares are the bytes that every segment replays. The replay is a copy of Lean
  v4.34.1's `Kernel.Environment.replay` (src/Lean/Replay.lean) with an index for each
  `addDecl` call in the fixed walk order. A segment adds the declarations before its start
  with `addDeclWithoutChecking`, sends each later one to `addDeclCore` (the full kernel
  check), and stops between two declarations at its deadline, after at least one check. A
  segment whose start is past the end of the walk fails with no receipt. The
  kernel adds an inductive type or the quotient in full in both cases (src/kernel/environment.cpp,
  `environment::add`). The segment that ends the walk runs the postponed constructor and
  recursor checks and Comparator's quotient post-check. A running hash of the added names
  links the segments. Each segment writes one JSON receipt.
- **Why the result is the same as one replay.** A full replay checks declaration *i*
  against the environment of declarations 0..*i*−1. A chain checks declaration *i* in exactly
  one segment, against declarations 0..*i*−1 added from the same export bytes (one sha256)
  in the same order, and each of those was checked in an earlier segment of the same chain.
  `prepare` refuses a `github-chain` profile on another toolchain than Lean v4.34.1
  (`verifier.CHAIN_TOOLCHAIN`) or with a tools file without `comparator_patches`.
  `setup` tests this before any submission code (`--bos-selftest`): on an export of about 630
  constants of Lean's `Init`, Lean's own `replay` and the segmented replay with one segment
  and with segments of 7, 23 and 97 declarations accept the export as it is and reject three
  tampered copies (a theorem with another theorem's proof, a definition with an ill-typed
  value, a constructor with a wrong field count), at the same declaration. It also tests a
  deadline stop after one declaration and its continuation, and that a segment from past the
  end of the walk is refused.
- **Final job.** It reads each chain job's receipt by the `leg_sha256` that the job wrote
  as an output (only receipts of this run and this verifier commit count), and accepts the kernel check only when the segments, in job order, all
  replay the export with the export job's sha256, each starts where the one before it
  stopped and with its hash, the first one ran the statement checks, and the last one ended
  the walk with the postponed and quotient checks. Any gap, overlap or mismatch gives
  `incomplete` (`chain_coverage`), never `passed`. It writes one receipt with the provenance
  of the chain (`chain.legs`; darkhipo's merged-receipt idea from PR #191) and uploads it
  under the normal receipt name, so the report job does not change. It copies `gate.json`
  of the export job (else of `build1`) only by the sha256 that the job's receipt holds
  (`chain_leg.gate_sha256`). Each chain job's receipt lists the sha256 of every file that the
  job uploads (`artifact_sha256`, written by `chain.py leg`). The final job copies into its
  archive, each only by that pin: the files of the export job (else of the last build job),
  as a normal run's archive has them (the step logs, `build.log`, `audit.log`,
  `challenge.log`, `export.log`, ...); each job's segment log as `check-<job>.log`
  (`segments_detail[].log`); and each job's receipt as `chain-<job>-receipt.json`
  (`chain.legs[].receipt`). `finalize` then lists every file of the archive in
  `artifact_sha256`, so every log that the final receipt names is in the archive with its
  hash, as the site's import requires (#204, run 43669454457: the archive had only
  `gate.json` and `receipt.json`, and the receipt named `audit.log`). An export job whose export and audit passed but that wrote no
  segment record gives `incomplete` (`no_segment_record`), not "Not verified".
- **Caps.** The profile's `chain` object: `max_build_jobs` and `max_check_jobs` (1 to 4,
  default 1) and `max_hours` (at most 30, from the start of `build1`). No job starts when
  the job before it ends after `max_hours`; this includes the export job. The queue lease has
  no time expiry, so a chain holds the queue for all its time: at most `max_hours` plus one
  job (350 minutes), plus the queue wait of each job and the final and report jobs. A chain
  that reaches a cap ends `incomplete` (`build_chain_cap`, `check_chain_cap`), never rejected.
- **Memory.** The peak of a segment is the high-water mark of the heaviest part of its range. It does
  not grow with the number of declarations the segment checks. On #187 (run 43564338682, 2026-11-14)
  segment 0 checked 93,664 declarations at a peak of 14.0 GB RAM and 0.2 GB swap; the last segment
  checked 17,514 after an unchecked prefix of 93,664 at 8.7 GB. In the measure run 44945639361
  (2026-11-21) check3 checked 22,765 declarations, four times fewer than that segment 0, at the same
  demand (13.78 GB RAM and 0.40 GB swap), and check4 peaked at 8.7 GB again. More parts therefore do
  not lower the peak of the heaviest segment. The profile's `chain.segment_parts` (0 to 5, default 0 =
  none) sets the size of a segment: each segment checks at most ⌈constants / segment_parts⌉
  declarations (Comparator `--bos-check` last argument). It is limited to `max_check_jobs` + 1,
  because the export job and the check jobs are the segments: with 5 parts the export job and four
  check jobs can cover the walk. The units of the export and
  check jobs get a swap file sized from the free disk of `/mnt`, less 10 GiB, from 16 to 64 GiB
  (`verifier.chain_swap_bytes`), and each job records the free disk of `/` and `/mnt` at its end
  (`chain_leg.disk_free_bytes`). Other units keep the 16 GiB file.
  Measured with the final Catalan profile on #187's request (measure run 44945639361, 2026-11-21, old
  receipt code: raw peaks with page cache): 7 h 01 min of the 30 h cap; one build job at 1 Lake worker
  (228 min, 11.0 GB raw, no OOM-kill; build pack 627 MiB), then the export job (22 min, 5.4 GB) and 4
  check jobs; the segments peaked at 2.1, 2.1, 4.4, 13.78 (92% of the cap) and 8.7 GB raw. Only
  check3 warned. Its no-cache peak is not known from that run (`sampled_peak_nocache_bytes`, task 393f7f42).
- **nanoda (a policy change, chain profiles only).** A chain runs no nanoda pass. On #187 it
  needed more than 26 GB. The receipt says `nanoda: incomplete (not_run_chain)`, and the
  verdict rule treats it like its other incomplete reasons (advisory), so a chain admits on
  the Lean kernel check and the axiom audit alone. Every other profile runs nanoda as before.
- **Re-runs.** The queue lease belongs to one run attempt (`queue_lease.assert_owner`), and the
  artifact names hold the run attempt. So "Re-run failed jobs" never continues a chain: the
  re-run ends `incomplete`, by design (fail-closed). A failed chain runs again as a whole.

## Trust and credit

OpenAI wrote the exact RAM formalization and all-length DFT reduction at
`openai/math` commit `fd4aeeb2ee4fc729c18d98444fed42fd0529eeeb`.
Our challenge changes seven names with suffix `Y` and changes the decimal
saving. All machine definitions and quantifiers remain unchanged. See `NOTICE`.

The submitted proof builds on Jacob Sussman's checker and framework and the
community circuit credited in PR #2. Authorship of that proof stays with its
authors. Comparator, Lean, nanoda, landrun, bwrap, the OS, and the pinned
Mathlib cache are part of the checking environment. Tool and source hashes
are included for audit. This runner does not perform line-by-line human review.

Logs can contain untrusted submission output. The controller does not stream
that output as Actions workflow commands. The authoritative gate is the exit
status of the pinned Comparator plus its completed acceptance output.

Local controller tests require only Python:

```sh
python3 -m unittest discover -s tests -v
```

Lean compilation runs in GitHub Actions, not on the office host.
