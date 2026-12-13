# Active branch build cache

Keep one development slot in the primary checkout. Use the standard entry points below.
The first invocation adopts existing compiler directories. The next ordinary build
after a branch change retires the previous slot's registered compiler trees and
Debug products. Switching Git branches alone does no work. The policy installs no
hooks. A linked checkout or detached build releases newly created cache trees at exit.
Do not create branch-named DerivedData directories. Explicit release, certification
and custom build paths remain separately owned. Raw Xcode and Swift commands
outside the wrappers do not participate.

| Project | Standard entry points | Cache report from repository root |
| --- | --- | --- |
| TVTestRig | Candidate builds and Scripts/run-host-tests.sh with the shared test-dd path | ruby Scripts/lib/build_cache.rb ttr report |
| JoesProxy Mac and Pro | Fastlane mac build, test, screenshots and default focused and host wrappers | ruby memlog/utility_scripts/build_cache.rb proxy report |
| ColdSpotting | Fastlane unit, package, performance, screenshot and E2E lanes | ruby scripts/build_cache.rb cold report |

Set BUILD_CACHE_SCHEDULED=1 for each scheduled invocation. GitHub's schedule
event also selects this policy. Use the existing scratch manager for artifacts.
Scheduled runs borrow the existing slot, leave pre-existing trees warm and
remove newly created compiler trees on exit, including failures and cancellation.
Files added inside a pre-existing tree stay there until rotation. This policy
does not cap total disk usage. Logs, results, original evidence, SourcePackages,
archives, signed release products and developer files stay outside rotation.
ColdSpotting localization CI uses private per-invocation compiler directories
inside its output folder and removes them separately.

The ignored .build-cache/history.json under .local-work (TTR) or build (other
projects) stores the latest 100 rows. No build arguments or log output are stored.
Use the report command after a branch change and the next comparable warm build.
Elapsed time includes the wrapped lane. Build time is recorded separately for
TTR candidate compilation, JoesProxy debug and focused preparation, and
ColdSpotting E2E and screenshot preparation. Test-only timing cannot estimate
rebuild cost. A sample compares the first successful switched build with its
immediate warm repeat on the same clean revision, lane, toolchain and cache
identities. Negative differences are retained. No matches means unknown.
This is an observed difference, including machine load and incremental work.
Compare several pairs before changing retention. No extra builds run for timing.

Cleanup uses the managed path list, ownership and identity checks under a lock.
If cleanup is pending, check the original process and active build reservations.
Retry through the normal entry point after the owner exits. A hard kill can
leave unregistered directories. Inspect unmatched output manually instead of
deleting locks or forcing cleanup. Preserve pins and evidence.

The helper and offline test next to this file are identical across projects.
Run test_build_cache.rb with BUILD_CACHE_TEST_ROOT pointing to a disposable
project-local test directory, or use TTR managed scratch. The tests use synthetic
branches and timing, including refusal and recovery cases.
