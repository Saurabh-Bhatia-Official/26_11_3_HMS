# CareSync Backend Master Progress — Build Recovery Checkpoint

**Repository:** `C:\Users\trupt\26_11_3_HMS2`  
**Branch:** `trupti-2`  
**Checkpoint date:** 2026-11-28  
**State:** stopped at build recovery checkpoint; no later master-plan phases started

## Worktree preservation

The repository was already extensively dirty before this checkpoint. At initial inspection, status included 83 tracked modified/deleted files and numerous untracked backend/frontend files from prior work. Those changes were not reset, stashed, checked out, cleaned, or reverted. The branch is still `trupti-2`.

The recent authorization work in this conversation touched these paths:

- `backend/src/main/java/com/caresync/backend/opd/service/OpdVisitService.java`
- `backend/src/main/java/com/caresync/backend/opd/service/OpdConsultationService.java`
- `backend/src/main/java/com/caresync/backend/reference/ReferenceService.java`
- `backend/src/main/java/com/caresync/backend/security/SecurityConfiguration.java`
- `backend/src/main/java/com/caresync/backend/common/AccessContext.java` (only the new role guard; the file already contained substantial pre-existing changes)
- `backend/src/test/java/com/caresync/backend/appointment/AppointmentControllerTests.java` (file already contained substantial pre-existing tests/changes)
- `backend/src/test/java/com/caresync/backend/opd/service/OpdConsultationServiceAuthorizationTests.java` (new test file)

Git history/status cannot identify when earlier dirty hunks were first introduced. Therefore, the list above identifies only edits made during the recent authorization work; the complete diff of these files also contains prior local changes.

## Phase status

| Work item | Status | Evidence / limitation |
|---|---|---|
| Phase 6 audit read | Inspected | `PHASE_6_BACKEND_SECURITY_TENANT_API_AUDIT.md` reviewed; top findings checked against current source. |
| OPD visit create role guard | Implemented; uncompiled and untested | Service now allows only HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, ADMIN, DOCTOR, NURSE and RECEPTIONIST, matching the pre-existing OPD read/queue allowlist. |
| Consultation write authorization | Implemented; uncompiled and untested | Service rejects non-DOCTOR writers; doctor visit assignment additionally matches tenant membership UUID, account ID and active DoctorProfile. Existing read roles remain unchanged. |
| Legacy admission role guard | Implemented; uncompiled and untested | `ACCOUNTS` removed from `/api/admissions/**`; `ReferenceService#createAdmission` allows the same existing route roles except ACCOUNTS. Other legacy roles preserved. |
| Focused tests | Attempted; not executed | All Maven attempts failed before test execution during compilation. |
| Full backend suite | Not run | Focused compilation did not succeed. |
| Phases 6.3–7 | Not started | Explicitly deferred by this checkpoint. |

## Build attempts and evidence

The commands used the existing file-only Maven mirror settings. No network repository was configured, and the existing `%USERPROFILE%\\.m2\\repository` was not changed.

1. Focused attempt using the existing isolated AppData repository:

   `mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\AppData\\Local\\Maven\\caresync-verification-repository' -f backend\\pom.xml '-Dtest=AppointmentControllerTests,OpdConsultationServiceAuthorizationTests' test`

   **Failed before tests.** javac raised `java.nio.file.AccessDeniedException` while closing its ZIP filesystem for `spring-boot-jackson-4.1.2.jar`. The JAR is not marked read-only. No evidence established that it was locked. Windows process command-line inspection was denied by the environment.

2. Same focused command with `-e`:

   **Failed before tests.** Full trace confirms the exception occurs in `ZipFileSystem.close` / `WindowsPath.toRealPath` during javac file-manager cleanup. The exact path was `C:\\Users\\trupt\\AppData\\Local\\Maven\\caresync-verification-repository\\org\\springframework\\boot\\spring-boot-jackson\\4.1.2\\spring-boot-jackson-4.1.2.jar`.

3. Focused attempt using a fresh repository under ignored `backend/target` and the existing read-only file mirror:

   `mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository' -f backend\\pom.xml '-Dtest=AppointmentControllerTests,OpdConsultationServiceAuthorizationTests' test`

   **Failed before tests.** JVM diagnostic `hs_err_pid25500.log` states native allocation of 1,128,704 bytes for `Chunk::new` failed; process working set was 296 MiB (299 MiB peak). This is a native/system allocation failure, not evidence of Java heap exhaustion. No test methods ran.

4. A bounded, forked compiler attempt was made once:

   `$env:MAVEN_OPTS='-Xms128m -Xmx512m'; mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository' '-Dmaven.compiler.fork=true' '-Dmaven.compiler.meminitial=128m' '-Dmaven.compiler.maxmem=512m' -f backend\\pom.xml '-Dtest=AppointmentControllerTests,OpdConsultationServiceAuthorizationTests' test`

   **Failed before tests.** Forked javac raised the same archive-cleanup `AccessDeniedException`, this time for `backend\\target\\phase6-verification-repository\\org\\yaml\\snakeyaml\\2.6\\snakeyaml-2.6.jar`. This JAR is also not marked read-only and its ACL grants the current user read/write. Test compilation then emitted missing-main-class errors because the preceding main compilation had failed. No tests ran. Per checkpoint rules, compilation was not retried again.

`Get-Process` found no active `mvn`, `javac` or `java.exe` named Maven process at inspection time, but several Java processes belonging to the VS Code Java language server were active. No process was terminated. Process command-line/handle inspection was blocked, so a held JAR handle is neither confirmed nor ruled out. Since failures affected multiple ordinary JARs in two different repositories and occurred during `toRealPath` at ZIP-filesystem close, the evidence points to the Windows/JDK filesystem/archive cleanup path or host process/resource pressure; it does not establish a specific lock or ACL cause.

The contemporaneous `hs_err_pid9344.log` is **not a Maven build diagnostic**: its recorded command line identifies the VS Code Red Hat Java language server using Temurin 25.0.4, with a 1,765 MiB peak working set, and reports failure to allocate 1 MiB. It evidences concurrent system memory pressure but cannot be attributed to Maven. It is not a heap dump.

## JVM diagnostic inventory

The following root-level files were found. None is tracked by Git. No `.hprof`, `.dmp`, or core file was found in the repository root or `backend/target`.

| File | Bytes | Last modified (local) | Evidence / attribution |
|---|---:|---|---|
| `hs_err_pid25500.log` | 52,962 | 2026-11-28 12:57:11 | Newly generated during the isolated-repository Maven attempt; command line records that Maven command and native OOM. |
| `replay_pid25500.log` | 711,438 | 2026-11-28 12:57:12 | Newly generated compiler replay data from the same Maven JVM failure. |
| `hs_err_pid9344.log` | 71,876 | 2026-11-27 22:46:40 | VS Code Java language server native-memory diagnostic; not shown to be from this Maven task. |
| `hs_err_pid11128.log` | 73,388 | 2026-11-27 22:47:08 | Earlier diagnostic; attribution not established by this checkpoint. |
| `replay_pid11128.log` | 822,301 | 2026-11-27 22:47:08 | Earlier replay data; attribution not established. |
| `hs_err_pid15324.log` | 13,110 | 2026-11-27 17:17:59 | Earlier diagnostic; attribution not established. |
| `hs_err_pid15508.log` | 73,639 | 2026-11-27 21:32:01 | Earlier diagnostic; attribution not established. |
| `replay_pid15508.log` | 838,675 | 2026-11-27 21:32:01 | Earlier replay data; attribution not established. |
| `hs_err_pid16064.log` | 72,087 | 2026-11-27 19:38:59 | Earlier diagnostic; attribution not established. |
| `replay_pid16064.log` | 941,464 | 2026-11-27 19:39:00 | Earlier replay data; attribution not established. |
| `hs_err_pid17280.log` | 72,372 | 2026-11-27 22:56:38 | Earlier diagnostic; attribution not established. |
| `replay_pid17280.log` | 844,187 | 2026-11-27 22:56:38 | Earlier replay data; attribution not established. |
| `hs_err_pid27468.log` | 69,765 | 2026-11-27 22:56:38 | Earlier diagnostic; attribution not established. |
| `replay_pid27468.log` | 474,001 | 2026-11-27 22:56:38 | Earlier replay data; attribution not established. |
| `hs_err_pid3268.log` | 52,831 | 2026-11-27 19:37:54 | Earlier native-memory diagnostic; attribution not established. |
| `replay_pid3268.log` | 852,387 | 2026-11-27 19:37:54 | Earlier replay data; attribution not established. |
| `hs_err_pid3484.log` | 74,626 | 2026-11-27 21:34:13 | Earlier diagnostic; attribution not established. |
| `replay_pid3484.log` | 1,171,283 | 2026-11-27 21:34:14 | Earlier replay data; attribution not established. |
| `hs_err_pid6900.log` | 74,361 | 2026-11-27 21:31:24 | Earlier diagnostic; attribution not established. |
| `replay_pid6900.log` | 1,388,709 | 2026-11-27 21:31:25 | Earlier replay data; attribution not established. |
| `hs_err_pid8520.log` | 76,719 | 2026-11-27 21:33:54 | Earlier diagnostic; attribution not established. |
| `replay_pid8520.log` | 1,170,117 | 2026-11-27 21:33:54 | Earlier replay data; attribution not established. |
| `hs_err_pid9332.log` | 70,847 | 2026-11-27 22:46:40 | Earlier diagnostic; attribution not established. |

No diagnostic file was deleted. The two PID 25500 files are conclusively tied to the current Maven attempt; all other older files are preserved pending user review.

## Authorization review and test status

- OPD creation checks `TenantContext` and then allows only the roles already allowed by the OPD queue service: HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, ADMIN, DOCTOR, NURSE and RECEPTIONIST. Accounts, Pharmacist, Lab Technician and Staff are denied.
- Consultation reads retain the existing allowlist. Writes now require DOCTOR, and a DoctorProfile must match the active tenant membership UUID and actor account and be active. Hospital administrators no longer write physician consultation fields through this service. No nursing-note/vitals policy was changed.
- Legacy admission route and service both exclude ACCOUNTS; ADMIN, HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, DOCTOR, NURSE and RECEPTIONIST remain permitted. Admission request fields do not contain bed/ward identifiers, so those legacy relations cannot be validated from this contract. Existing patient/visit same-hospital and same-patient checks remain intact.
- Tests were updated/added for administrator denial, assigned doctor create/update, Nurse denial, non-clinical OPD create denial, cross-hospital consultation denial, and direct service rejection before repository access. The direct service test passed; the cross-hospital consultation API test failed because it expected 404 but received 403. There is not yet a focused Accounts legacy admission regression test.
- No source change was made to migrations V13–V17. No migration or database was executed or modified.

## Next action

### Final controlled attempt checkpoint (2026-11-28)

Preflight recorded branch `trupti-2`; the dirty worktree remains intact. `git status --short` still reports the existing tracked changes and untracked project files described above, plus this progress document and the new OPD authorization test. No Maven or Javac process was running.

Resource inspection found seven active Java processes, all with executable paths under the VS Code Red Hat Java extension's JRE 25.0.4. Their combined working set was approximately 4.07 GiB. Windows reported only 557 MiB available physical memory. `Get-CimInstance Win32_OperatingSystem` was denied, but the Windows Memory performance counter returned available memory. No workspace-specific VS Code restart/close control is available through this shell, and terminating Java processes would risk closing unidentified IDE work. I did not terminate any process.

The existing `backend/target/phase532-maven-settings.xml` uses only the file mirror `file:///C:/Users/trupt/.m2/repository`; the chosen isolated repository remains `backend/target/phase6-verification-repository`. **No Maven command was run in this final controlled attempt** because the required resource-reduction step could not be safely performed and available memory remained below the prior Maven native allocation failure. This is a deliberate preflight stop, not a test pass/failure. No new JVM diagnostics were created during this checkpoint.

The authorization source files and tests were not changed during this recovery checkpoint. The changes from the prior authorization work remain as previously described, including restoration of the original `/api/visits` role list and exclusion of ACCOUNTS specifically from `/api/admissions/**`.

**Next action:** have the user close or reload this workspace (or otherwise gracefully pause the VS Code Java language server), then recheck memory and process state. Only if resource pressure is materially reduced, run exactly one focused Maven command against `backend/target/phase6-verification-repository` with the file-only settings. Stop immediately on any compilation error; run the focused tests only if compilation completes. Do not run the full suite until focused tests pass.

### Follow-up resource recheck (2026-11-28)

The user requested one final controlled attempt only after the VS Code language-server processes had been released. The branch and dirty status were rechecked; branch remains `trupti-2` and the pre-existing dirty files remain present. Seven Java processes are still running from the VS Code Red Hat Java extension JRE. No Maven/Javac process is running. Available memory is **426 MiB**, down from the prior checkpoint's 557 MiB. There is no workspace-specific VS Code restart/close facility available in this shell, and no Java process was terminated.

Because the requested resource reduction did not occur and free memory is lower, **no Maven compilation command was run**. No test was run and there is no new error/diagnostic from this follow-up. The existing isolated repository and read-only mirror configuration remain unchanged. Authorization code and tests remain untouched. Stop here; next action is for the user to close/reload the VS Code workspace or otherwise release the Java language server, then request another preflight. No build attempt should occur until that preflight shows the VS Code Java processes have ended and available memory has materially recovered.

### One controlled focused build (2026-11-28)

Preflight still showed branch `trupti-2` and the pre-existing dirty worktree. Available memory had recovered to **1,342 MiB**. Five Java processes were active (four with VS Code Java extension JRE paths, one JDK 21 process), total Java working set about **2.09 GiB**. No Maven/Javac process was running. The previously selected file-only mirror and isolated repository were present. One Maven command was run and no parallel build was started:

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository' -f backend\\pom.xml '-Dtest=AppointmentControllerTests,BusinessApiTests,OpdConsultationServiceAuthorizationTests' test`

**Compilation succeeded; focused tests failed.** Exit code 1. Surefire ran 21 tests: 20 passed, 1 failed, 0 errors, 0 skipped. `BusinessApiTests` was 10/10; `OpdConsultationServiceAuthorizationTests` was 1/1. `AppointmentControllerTests.consultationCrudIsTenantScopedAndRoleProtected` failed one status assertion: expected 404 for cross-hospital PUT by ADMIN, got 403 because the newly enforced write-role check rejects the actor before attempting the tenant-scoped visit lookup. No second build/test attempt was made; the full suite was not run. Maven output is at `backend\\target\\caresync-controlled-focused-tests.log`; Surefire XML/text reports are under `backend\\target\\surefire-reports`.

No new JVM crash/replay diagnostic was reported by this run. Authorization code and tests were not edited during this checkpoint. Existing frontend changes, migrations and databases were untouched. The isolated repository and user's Maven cache were not modified except Maven's use of its dedicated `backend/target` isolated repository; the file mirror remained read-only.

**Next blocker:** review whether returning 403 before lookup is acceptable (both statuses deny access) or whether the test's non-disclosing 404 contract should be preserved by restructuring service authorization without exposing cross-tenant resource existence. Do not rerun tests or alter this behavior until the result is reviewed. Full backend suite remains unverified.

### Approved test-only correction and focused verification (2026-11-28)

The approved correction changed only `backend/src/test/java/com/caresync/backend/appointment/AppointmentControllerTests.java`: cross-hospital ADMIN consultation PUT now expects 403; a cross-hospital authenticated Doctor PUT expects 404; and a same-hospital authenticated but unassigned Doctor PUT expects 403. Existing assigned Doctor success and Nurse/ADMIN denial assertions remain.

Focused command (isolated Maven repository, file-only mirror):

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository' -f backend\\pom.xml '-Dtest=AppointmentControllerTests' test`

**Exit code 0.** `AppointmentControllerTests`: 10 tests, 10 passed, 0 failures, 0 errors, 0 skipped. Compilation succeeded. This focused class verified the assigned doctor can write, same-hospital unassigned doctor is denied, foreign-hospital doctor receives not-found, and ADMIN/Nurse writes remain denied. No full suite was run. Output is `backend\\target\\caresync-appointment-controller-tests.log`.

No production code, migration, frontend file, or database changed. Current worktree changes outside the test class and this progress document remain preserved. Full backend suite and unrelated security/tenant phases remain unverified.
