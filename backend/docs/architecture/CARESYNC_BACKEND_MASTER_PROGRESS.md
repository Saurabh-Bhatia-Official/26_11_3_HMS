# CareSync Backend Master Progress â€” Build Recovery Checkpoint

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
| Phases 6.3â€“7 | Not started | Explicitly deferred by this checkpoint. |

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
- No source change was made to migrations V13â€“V17. No migration or database was executed or modified.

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

### Focused IPD backend regression verification (2026-11-28)

Branch at verification: `trupti-2`. Existing dirty worktree changes were preserved. `IpdControllerTests` configures a dedicated in-memory H2 database with Hibernate `create-drop` and Flyway disabled; no migration or persistent database was used.

Exact command:

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository' -f backend\\pom.xml '-Dtest=IpdControllerTests' test`

**Exit code 0.** Compilation succeeded. `IpdControllerTests`: 15 tests, 15 passed, 0 failures, 0 errors, 0 skipped; elapsed test time 129.8 s. Maven output: `backend\\target\\caresync-ipd-controller-tests.log`. No full backend suite was run.

Coverage confirmed by source/test inspection and execution includes: cross-hospital admission detail and child mutation denial; cross-hospital patient, visit, and bed references on create; duplicate admission retry and bed double-allocation prevention; role matrix including Nurse care/read and denied Receptionist/Accounts/platform/unauthenticated; assigned-doctor cancellation and inactive/mismapped/cross-hospital membership defenses; nurse discharge filtering; discharge authorization; cancellation idempotency and bed release; cancellation versus note/treatment/transfer/discharge serialization; concurrent active bed allocation.

The class does not prove V15 PostgreSQL execution, real-data backfill/preflight results, PostgreSQL-specific constraints/partial indexes, or production DB roles/RLS. Tests do not comprehensively cover every permutation of unauthorized role versus every individual clinical operation, explicit retry-conflict payloads for all record types, or runtime database failure/rollback behavior. No production source, migration, frontend, or database changed in this verification. Full suite remains unverified.

## Master continuation reconciliation (2026-11-28)

This matrix is an incremental checkpoint. Existing dirty worktree files were preserved; current implementation status below is based on current source inspection plus the test evidence recorded above. Pass refers only to the named executed suite and does not establish untested module behavior.

| Phase / requirement | Existing implementation | Test evidence | Remaining work / dependency | Status |
|---|---|---|---|---|
| 6.1 OPD visit and consultation authorization | Role guard exists in `OpdVisitService`; consultation service restricts writer role and checks doctor membership/profile; appointment test class covers assigned/unassigned and cross-hospital writes. | `AppointmentControllerTests` 10/10 and `IpdControllerTests` 15/15 are recorded above. Focused direct OPD service authorization test was previously listed as unexecuted; no newer run evidence is recorded. | Verify current OPD service tests and policy for nurse-authored observations versus physician fields; no role-policy expansion without decision. | Partially verified |
| 6.2 Legacy admission authorization | `ReferenceService` role guard and `/api/admissions/**` matcher exclude Accounts. Patient/visit tenant checks exist. | No Accounts-specific legacy regression test or recent legacy admission suite result is recorded. | Verify route/service role parity, linked-resource checks, UUID/numeric compatibility; add focused tests if gaps are clear. | Implemented; verification gap |
| 6.3 Membership and tenant isolation | JWT principal and tenant filter/context exist; services use hospital UUID or legacy numeric hospital scope in different modules. | `IpdControllerTests` 15/15 covers selected IPD cross-tenant and identity cases. No full current membership/cross-module suite result is recorded. | Audit context lifecycle, async/background behavior, legacy account cutover, SUPER_ADMIN and tenant-scoped repositories; no production backfill. | Partially implemented; verification pending |
| 6.4 Clinical audit attribution | Security, membership, and doctor-staff-link audit entities exist; IPD cancellation emits an event. Prior audit reports incomplete tenant/resource/actor attribution and missing reads in several modules. | Doctor identity audit rollback coverage was not fully executed per prior checkpoint; no complete clinical audit test evidence here. | Define actor/resource attribution policy and audit coverage; append-only enforcement and missing fields may require approved schema change. Do not invent identity or purpose. | Partial; policy/schema dependency |
| 6.5 Full backend regression | Maven environment has isolated repo and file-only settings. | Focused suites: Appointment 10/10 and IPD 15/15. Older audit says 247/247 passed, but that predates latest dirty source; it is not current verification. | Run full suite after resolving the JDK/archive compilation blocker and focused tests pass. | Not currently verified |
| Bed inventory synchronization | Backend facility bed list/detail and IPD lifecycle APIs exist. Legacy Flutter bed GET/PUT paths are not implemented server-side; no frontend edits are permitted. | Backend bed/facility test status is not established by latest named focused suites. | Choose API compatibility and role policy; bedNo-only mutation is ambiguous. Do not alter admission lifecycle authority. | Blocked by contract/role decisions |
| Phase 7 API inventory | Prior audit contains a broad source inventory and findings. | Prior 247-test run is historical; latest Appointment/IPD evidence is current as recorded. | Reconcile every controller/DTO/service/repository/test against current source and Flutter contracts; classify each API. | Pending |
| 7A Staff | Staff entities/services/controllers exist. | No current focused staff test evidence recorded. | Inspect CRUD, tenant, role, pagination, identity mapping, and audit. | Pending verification |
| 7B Laboratory | Lab implementation exists per prior audit. | No current focused lab test evidence recorded. | Inspect lifecycle, verification/amendment policy, tenant links, pagination, audit. | Pending verification/policy |
| 7C Pharmacy | Pharmacy implementation and locking exist per prior audit. | No current focused pharmacy result recorded. | Inspect idempotency, ledger traceability, authorization and retry semantics. | Pending verification |
| 7D Billing/payments | Billing APIs exist; prior audit reports payment idempotency and catalog/pricing policy risks. | No current focused billing suite result recorded. | Resolve payment/refund/pricing policies; preserve financial records; inspect locking/audit. | Pending verification/policy |
| 7E Reports/dashboard | Dashboard service and reports exist. | No current focused report suite evidence recorded. | Verify tenant scoping, timezone, aggregation, pagination and role matrix. | Pending verification |
| Migration review V13-V17 | Migration files are present as untracked worktree files and must be preserved. | Source review only in prior records; none executed. No PostgreSQL runtime validation established here. | Inspect compatibility and schema/entity alignment without modifying or executing files. | Review pending; execution prohibited |
| Final completion report | Prior architecture and progress documents exist. | This continuation is not a completion state. | Create completion report only after acceptance criteria have verified evidence; distinguish blockers. | Not complete |

### Next safe action

Continue with Phase 6.2 and 6.3 source/test verification, then Phase 6.4 audit coverage mapping. Do not modify migrations or Flutter. Bed reconciliation remains an API/role contract gap and should not be implemented by guessing allowed readers or ambiguous bedNo mutations.

### Phase 6 / Phase 7 continuation update (2026-11-28)

#### Reconciliation and concrete fix

Confirmed current branch `trupti-2`. The worktree was already dirty at entry and remains preserved. Current source inspection confirms `ReferenceService.createAdmission` explicitly allows ADMIN, HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, DOCTOR, NURSE and RECEPTIONIST and excludes ACCOUNTS. Patient and visit lookups use the authenticated legacy numeric hospital ID and the visit is checked against the same patient. Legacy `createVisit` has no service role guard; `/api/visits/**` has an existing broad role matcher. Whether Accounts, Nurse or Receptionist may create visits is a policy question and was not changed.

A patient create-race defect was confirmed: `PatientCreationTransaction.samePayload` compared `isVip` and `notes`, while the outer `PatientService.samePayload` recovery after `DataIntegrityViolationException` did not. The recovery could return an existing patient for a duplicate UUID even if only VIP or notes differed.

Implemented the minimal comparison fix in `PatientService.samePayload` and added `PatientServiceCreateRaceTests` with separate VIP-mismatch and notes-mismatch cases. Source changed; compilation/test remains unverified.

#### Verification attempt

Exact command:

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository' -f backend\\pom.xml '-Dtest=PatientServiceCreateRaceTests' test`

Maven reached test compilation, then exited 1 at `maven-compiler-plugin:3.15.0:testCompile`. The reported fatal compile path was `backend\\target\\phase6-verification-repository\\org\\hibernate\\models\\hibernate-models\\1.1.2\\hibernate-models-1.1.2.jar`. No tests executed. This resembles the previously documented JDK/archive cleanup failure, but the short output did not establish the exact lower-level exception. No retry was made. No migration, database, Neon or frontend work occurred.

#### Current status and blocker

- Phase 6.1 focused Appointment test evidence: 10/10 passed, as recorded above; OPD service-specific suite not rerun in this continuation.
- Phase 6.2 Accounts exclusion: present in route and service; dedicated test coverage remains missing/unverified.
- Phase 6.3: tenant filter binds a request-scoped TenantContext from active membership and clears it in `finally`; broader repository/background-job and legacy cutover audit remains open.
- Phase 6.4: no complete tenant/resource-attributed clinical audit solution has been established; audit policy/schema work remains a blocker.
- Phase 6.5: full suite not run; focused patient race suite did not execute due compiler environment failure.
- Bed reconciliation: backend/frontend contract and role policy remain unresolved; no implementation made.
- Phase 7 inventory and modules 7A-7E remain pending source reconciliation and test evidence.

Changed in this continuation: `PatientService.java` same-payload recovery comparison; added `PatientServiceCreateRaceTests.java`; appended this progress report. These source changes are not marked verified. Next action: resolve the isolated Maven/JDK archive compilation blocker, rerun only `PatientServiceCreateRaceTests`, then continue Phase 6.2-6.4 verification and Phase 7 module by module. Do not claim full completion based on historical suite results.
### Maven dependency/archive investigation (2026-11-28)

#### Repository and previous failure

Branch is `trupti-2`; the pre-existing dirty worktree remains preserved. The previous focused command was:

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository' -f backend\\pom.xml '-Dtest=PatientServiceCreateRaceTests' test`

It exited 1 during `maven-compiler-plugin:3.15.0:testCompile`, before tests ran. Maven's exact final diagnostic was `Fatal error compiling: C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-verification-repository\\org\\hibernate\\models\\hibernate-models\\1.1.2\\hibernate-models-1.1.2.jar`. The short output did not reveal a lower-level javac cause.

#### Artifact checks

- `hibernate-models-1.1.2.jar`: `jar tf` exit 0; ZIP reader found 190 entries; 218,867 bytes. SHA-256 is `D683D70E2592B23C5F2FBC3510D2E087AA61F2AC399A9090B941A1A42D3F3A98` in the old isolated repo, AppData verification repo, and `%USERPROFILE%\\.m2` cache. Local SHA-1 sidecar also matches. No evidence of corruption or invalid JAR structure.
- Effective dependency tree (command below) confirms `hibernate-models:1.1.2` is a runtime transitive dependency via `hibernate-community-dialects:7.4.13.Final` -> `hibernate-core:7.4.13.Final`, not a direct application dependency.
- A separate isolated repository was used for further work: `backend\\target\\phase6-patient-investigation-repository`. It was populated through the settings' file-only mirror of the existing `%USERPROFILE%\\.m2\\repository`; no network source was configured.
- On the second focused test attempt, compilation failed earlier in main compile on a different dependency: `spring-boot-starter-micrometer-metrics-4.1.2.jar`. This artifact is 4,748 bytes, `jar tf` exit 0, and its SHA-256 matches the local Maven cache (`F2C09F98F74399A7F752B3C6206A76E7826D951BAD29FF4C25AE5A6CCB522BC6`). No tests ran.

#### Maven / compiler configuration

Maven is 3.9.16. Java is Oracle JDK 21.0.12 (Windows amd64). `backend\\pom.xml` declares Spring Boot parent 4.1.2 and `java.version=21`. Effective POM confirms `maven.compiler.release=21` and compiler plugin 3.15.0 (inherited from Boot parent), with parameter metadata enabled. The failure occurs while javac scans a classpath JAR, before a Java source diagnostic. Source/test compilation correctness is therefore not established.

Exact successful diagnostic commands:

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-patient-investigation-repository' -f backend\\pom.xml '-Dincludes=org.hibernate.models:hibernate-models' org.apache.maven.plugins:maven-dependency-plugin:3.6.1:tree`

Exit 0. Effective POM:

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-patient-investigation-repository' -f backend\\pom.xml org.apache.maven.plugins:maven-help-plugin:3.5.2:effective-pom '-Doutput=target/caresync-effective-pom.xml'`

Exit 0. A first offline dependency-plugin invocation exited 1 because plugin version 3.10.0 was absent from that isolated repo; the verified local cache had 3.6.1, which succeeded through the file mirror.

Focused alternate-repository attempt:

`mvn -s backend\\target\\phase532-maven-settings.xml '-Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-patient-investigation-repository' -f backend\\pom.xml '-Dtest=PatientServiceCreateRaceTests' test`

Exit 1 during `maven-compiler-plugin:3.15.0:compile` with fatal path to `spring-boot-starter-micrometer-metrics-4.1.2.jar`. No test methods executed. No code change was made to work around the environment, and no repeat compile was attempted.

#### Conclusion and gate

Corrupted dependency, invalid JAR content, missing dependency resolution, and a source-level compile error are not supported by current evidence. The same failure pattern across two distinct, structurally valid, hash-matching classpath JARs in two isolated repositories is consistent with the previously observed Windows/JDK archive filesystem/access failure, but the precise OS/JDK root cause remains undetermined. A compiler-version incompatibility is also not proven; the configured Java release and JDK major versions match. Stop before Phase 6 continuation as required until the JDK/classpath archive failure can be resolved safely.

`PatientServiceCreateRaceTests` remains unexecuted: 0 passed, 0 failed, 0 errors, 0 skipped (no test methods launched). The VIP/notes fix is unverified. Existing Appointment and IPD results remain historical evidence only. No `pom.xml`, application source, migration, database, or frontend file was changed during this investigation. No Neon/production access or migration execution occurred. The only new build artifacts are under ignored `backend\\target`, including the separate verification repository and effective POM.
#### Diagnostic command detail correction

There were two unsuccessful `dependency:tree` prefix-resolution attempts before the successful explicit-plugin invocation. The offline attempt failed because `maven-dependency-plugin:3.10.0` was not in the isolated repository. The online-mode Maven invocation remained restricted to the configured `file:///C:/Users/trupt/.m2/repository` mirror and also failed because that exact plugin version was absent there. Inspection found cached plugin versions 3.6.1, 3.4.1 and 3.5.2; explicit `maven-dependency-plugin:3.6.1:tree` succeeded. No external repository or network dependency source was used.
### Windows/JDK compiler blocker: full reproduction (2026-11-28)

#### Reproduction and classification

The blocker is now reproducible outside the CareSync project using the same Oracle JDK 21.0.12 and Maven compiler plugin 3.15.0. A tiny temporary Maven project was created under `%TEMP%\\caresync-jdk-check-2efe0a140bbe4979a055884cc28efaa7`; its POM declares Java release 21, `fork=false`, and a system-scoped copy of the hash-verified Spring Boot JAR. No project source/POM/dependency was changed.

The initial `mvn ... compile` probe did not reach the compiler: it exited 1 because the local file mirror lacks the probe POM's default `maven-resources-plugin:3.4.0`. The explicit compiler-goal probe bypassed resources and reproduced the project failure.

Exact command:

`mvn -e -X -s C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase532-maven-settings.xml -Dmaven.repo.local=C:\\Users\\trupt\\26_11_3_HMS2\\backend\\target\\phase6-patient-investigation-repository -f C:\\Users\\trupt\\AppData\\Local\\Temp\\caresync-jdk-check-2efe0a140bbe4979a055884cc28efaa7\\maven-probe\\pom.xml org.apache.maven.plugins:maven-compiler-plugin:3.15.0:compile`

**Exit 1, reproducible.** Full Maven debug/stack output is at `%TEMP%\\caresync-jdk-check-2efe0a140bbe4979a055884cc28efaa7\\maven-compiler-debug.log`.

The compiler logged this option set (abbreviated only for build output paths; complete line is in that log):

`-d <temp>\\maven-probe\\target\\classes -classpath <temp>\\maven-probe\\target\\classes;<temp>\\maven-probe\\lib\\Spring.jar; -sourcepath <temp>\\maven-probe\\src\\main\\java -s <temp>\\maven-probe\\target\\generated-sources\\annotations -g --release 21 -encoding UTF-8 -XDuseUnsharedTable=true`

Maven debug confirms `Using compiler 'javac'`, `CompilerReuseStrategy: reuseCreated`, `fork=false`, and `Command line options` passed through the in-process compiler. No external javac process, module path, or compiler argument file was used. The Java class file exists after Maven exits 1, proving the failure occurs after source compilation while javac closes its JAR archive container.

Complete causal chain from the Maven stack:

`LifecycleExecutionException: Fatal error compiling` -> `MojoExecutionException` -> `CompilerException: <jar path>` -> `java.nio.file.AccessDeniedException: <same jar path>` at `WindowsLinkSupport.getRealPath` / `WindowsPath.toRealPath` -> `ZipFileSystemProvider.removeFileSystem` -> `ZipFileSystem.close` -> `JavacFileManager$ArchiveContainer.close` -> `JavacFileManager.close` -> `JavaxToolsCompiler.compileInProcess`.

The direct JDK checks reproduce the underlying Windows/JDK path failure independently of Maven and dependency contents:

- A minimal BOM-free Java 21 program compiled and ran: javac 0, java 0.
- Direct javac against the Spring Boot JAR and `hibernate-models` separately returned 0 and wrote class files, but printed javac's internal ?An exception has occurred in the compiler (21.0.12)? diagnostic with `AccessDeniedException` during `JavacFileManager.close`.
- Copying both verified JARs to the user temp directory did not remove the exception; the stack named those temp copies, so the repository path and project ACL are not the cause.
- A small Java path probe found `Files.exists`, `Files.isReadable`, `Files.readAttributes`, `File.getCanonicalPath`, and `Files.readAllBytes` succeed. `Path.toRealPath()` and `toRealPath(NOFOLLOW_LINKS)` fail with `AccessDeniedException` on a plain text file, a directory, and JARs both in the project and temp directory.
- Windows paths are below 150 characters. Direct file-share-open checks with read/write/delete sharing succeeded. Temp ACL grants the sandbox identity Modify and the current user Full Control. There was no Maven or javac process at initial inspection. Later Java processes included VS Code Java language-server JVMs; none were terminated. A lock is not established as the cause.
- `Get-MpComputerStatus` and `root/SecurityCenter2` inventory both returned Access Denied. Security software status is therefore unknown; nothing was disabled.

#### Root cause

**Confirmed failure class:** Windows/JDK file-path resolution (`Path.toRealPath`) returns `AccessDeniedException` for ordinary readable files and directories inside this managed execution environment. javac's ZipFS archive cleanup calls that API, emits its internal exception, and Maven's in-process compiler plugin converts it to a build failure. This is not a corrupt dependency, invalid JAR, source/test error, Maven dependency resolution problem, command-line length problem, or module-path issue.

**Underlying reason for the OS/JDK AccessDenied remains unknown.** Evidence does not distinguish Windows security policy/sandbox interception, endpoint protection, a JDK 21.0.12 Windows provider defect, or another host-level filter. Defender/security-product inspection was denied, so antivirus involvement cannot be confirmed or ruled out. Classifier: confirmed Windows/JDK path-access failure; exact host cause unknown.

#### Safe remediation proposal

Do not change project configuration or skip compiler checks. The next safe diagnostic is a separately installed, approved patched JDK tested side-by-side with this same temporary PathModes probe and temporary Maven compiler probe; do not change `JAVA_HOME`, PATH, or project settings without approval. If another approved JDK also fails `toRealPath`, the remaining investigation belongs at the managed Windows security/filesystem layer; request administrator/security-team review of the AccessDenied event and endpoint-protection logs. Do not disable controls. No source or test verification is reliable until one of these probes passes without the internal exception.

`PatientServiceCreateRaceTests` was not run in this investigation: 0 passed, 0 failed, 0 errors, 0 skipped. The master sequence remains stopped before Phase 6/7. No application source, `pom.xml`, migrations, DB, or frontend changed. The only workspace edit is this progress-report append; all diagnostic source, JAR copies and logs are under `%TEMP%`. Branch and dirty worktree were preserved.
Diagnostic note: the first scratch Hello.java write used a UTF-8 BOM and javac correctly rejected that scratch input; it was rewritten as BOM-free UTF-8. The subsequent minimal Java compile/run succeeded (exit 0), so the BOM error is not part of the CareSync/Maven blocker.

### Remaining Phase 6 / Phase 7 source investigation (2026-11-28)

#### Safety and evidence

- Start and end branch: `trupti-2`.
- The initial and final `git status --short` show the same extensive pre-existing dirty/deleted/untracked application and documentation changes; no reset/stash/checkout/clean/revert was performed. The `CARESYNC_BACKEND_MASTER_PROGRESS.md` file was already dirty before this investigation. No source, POM, migration, database, JDK, or frontend file was changed in this investigation.
- Read-only source inspection only. Maven/Javac/Flutter tests and database operations were not run. The JDK failure remains a runtime verification blocker but did not block source review.
- Created `backend/docs/architecture/CARESYNC_BACKEND_API_INVENTORY.md`, documenting all 137 controller method mapping declarations and module findings. This inventory supplements rather than replaces prior audit history.

#### Module status summary

| Module | Source status | Key evidence/findings | Test evidence |
|---|---|---|---|
| Staff | `PARTIALLY_IMPLEMENTED` | CRUD/list/detail and department subresource; tenant scoped through `AccessContext`; soft delete; numeric IDs; no search/pagination; no direct AuthAccount/membership link; DoctorProfile staff mapping is separate and audited. | Staff request/mapper tests and BusinessApi phone validation exist; not executed in this task. |
| Laboratory | `PARTIALLY_IMPLEMENTED` | Catalog, order, collection, processing, results, verify and deliver; tenant-checked patient/staff/test; order row lock; results embedded and actor stored as account ID; no detail/correction/history/cancel/report route; unpaged list/status in-memory; no idempotency. | BusinessApi lifecycle/result validation exists; no dedicated controller suite; not executed. |
| Pharmacy | `PARTIALLY_IMPLEMENTED` | Catalog, supplier, batches, receipt, adjustments, dispensing; tenant validation; pessimistic batch lock plus conditional decrement; actor IDs on adjustment/dispensing; no purchase workflow, void/reversal or request idempotency; unpaged. | BusinessApi covers FEFO, shortage, expired batch and concurrent oversell behavior; not executed. |
| Billing/payments | `PARTIALLY_IMPLEMENTED` | Invoice/payment/catalog APIs; tenant validation, invoice row lock, due-balance check, arithmetic guards; line prices/tax/catalog IDs accepted from client; no idempotent payment, refund/reversal or payment history API; unpaged. | BusinessApi invoice/payment totals tests and one BillingService input test exist; no retry/refund/concurrent payment tests found; not executed. |
| Reports/dashboard | `PARTIALLY_IMPLEMENTED` | Tenant-scoped dashboard uses hospital UUID aggregate queries and limit 5; legacy reports use numeric hospital IDs; dates/revenue are UTC despite hospital timezone setting; no IPD occupancy/lab/pharmacy aggregate surfaces found. | Dashboard tests exist; no runtime verification. |
| Hospital settings | `PARTIALLY_IMPLEMENTED` | Hospital registration, approved-hospital lookup, current profile and timezone update. No general operational settings persistence, hospital activation/deactivation endpoint or policy. | Registration lifecycle/rate limiter/controller tests exist; not executed. |
| Platform Super Admin | `PARTIALLY_IMPLEMENTED` | Platform registration review/approve/reject only. Matcher and service require SUPER_ADMIN with no hospital ID; tenant filter blocks hospital business APIs; no implicit clinical data access or support/break-glass route. | Hospital lifecycle/security tests exist; no runtime verification. |
| Membership/tenant isolation | `PARTIALLY_IMPLEMENTED` | Active membership resolution, status/role state, target hospital-scoped lookups, token revocation on role/status change, membership audit. Request-scope context clears in filter `finally`; `AccessContext` verifies principal/context. Application-level predicates; no RLS evidence; V3 omits legacy backfill. | Membership and tenant filter tests exist; broader repository/background-job/RLS coverage not established; no runtime verification. |
| Clinical audit attribution | `PARTIALLY_IMPLEMENTED` / `BLOCKED_BY_POLICY` | Generic audit only event/account/time; OPD/IPD/lab author columns generally numeric account ID; no consistent tenant/resource/action/purpose/outcome or read audit. Doctor-staff-link audit is specific but not general PHI audit. | Audit behavior has narrow doctor staff-link tests; comprehensive clinical audit tests/policy absent. |
| API inventory / Flutter contracts | `PARTIALLY_IMPLEMENTED` | 137 mapping declarations catalogued. Identified missing legacy bed and appointment routes; lab order number vs numeric route ID; invoice number vs numeric route ID. Bed status writes cannot be safely substituted for IPD lifecycle. | Source comparison only. |

#### Critical findings and next priorities

1. **P0 ? Tenant database defense:** No PostgreSQL RLS policy evidence; several data relations are protected mainly through service predicates and non-composite references. Existing RLS design document describes target architecture but is not proof of deployed enforcement.
2. **P0 ? Clinical audit:** Existing generic audit cannot establish which hospital/member accessed which clinical resource, for what action/purpose, with what result. Required event semantics, retention, correction and emergency-support policies require stakeholder decision.
3. **P1 ? Retry integrity:** Billing payment and pharmacy dispensing do not have persisted request idempotency keys. Row locks limit overpayment/overselling but cannot tell a retry from a new valid transaction.
4. **P1 ? Frontend API contract:** No backend route for `/api/admissions/beds` or `/api/admissions/beds/{bedNo}` or `/api/appointments/**`; frontend outbox additionally uses lab `orderNo` and billing `invoiceNo` where controller path variables parse numeric `long` IDs. Contract reconciliation is required before claiming online sync compatibility.
5. **P1 ? Financial policy:** Invoice item price/tax values are client-provided; authoritative pricing, tax, refund, reversal and audit rules are unresolved. Do not implement guessed financial policy.
6. **P1 ? Legacy account onboarding:** Membership-required hospital authentication can reject old account rows where V3 did not create membership. Safe exact identifier-based onboarding/backfill and support process are unresolved.
7. **P2 ? Operational gaps:** Unbounded list reads, sparse lab/pharmacy/billing tests, UTC date reporting, and limited settings/report modules need scoped contracts and tests.
8. **Migration gate:** V13?V17 are present in worktree and remain unexecuted. Local/default/local-postgres Hibernate `update` can mutate schema; Neon profile is `validate` with Flyway disabled. No profile was run and no DB was accessed.

#### Implementation disposition

No application fix was applied because remaining high-impact issues require stakeholder policy, contract, or schema choices, and compile/test verification is still blocked. The API inventory records independent safe follow-up tasks and the exact unresolved decisions. The next safe sequence is: (1) restore a reliable same-JDK compiler environment without system changes; (2) approve financial idempotency and pricing contracts; (3) approve clinical audit semantics and tenant database/RLS rollout; (4) reconcile frontend outbox contracts (including bed lifecycle authority); (5) implement/test one module at a time with disposable local test infrastructure; (6) establish migration deployment state without production access; (7) complete full regression only after compilation is reliable.

### Staff Management implementation checkpoint (2026-11-28)

#### Scope and source status

Branch remains `trupti-2`. Existing dirty work was preserved. Before this task, `StaffRepository.java` already had a local modification for the dashboard staff count; that existing change was retained while adding the staff search query. No frontend, migration, database or environment files were changed. V13-V17 were not edited or executed.

Existing staff storage already includes globally unique `staff.uuid`, numeric `hospital_id`, `is_deleted`, `is_active`, and a nullable department FK. The implemented endpoint used `StaffDtos.StaffRequest` (without UUID) and `StaffService`; a separate `StaffCreateRequest` and mapper had tests but were not wired into the controller. `StaffMember` had no account or membership relation. Staff management route matcher already allowed only ADMIN, HOSPITAL_ADMIN and HOSPITAL_SUPER_ADMIN.

#### Implemented source changes (not runtime-verified)

- Added service-level administrator role checks to every staff and staff-department operation, matching the existing endpoint matcher.
- Added tenant-scoped database search/page query with search over name, email, phone and registration number; designation/role, department and active filters; stable allowlisted sort; and `PaginationResponse` metadata.
- Added `GET /api/staff/page` with page 0 default, size 20 default, maximum size 100, page/size validation and `name|role|createdAt|updatedAt|active` sort fields.
- Preserved `GET /api/staff` list response shape as a JSON array, added query/department/active filters, and bounded its query to 100 rows. This retains wire shape but older clients will see only the first 100 staff; Flutter pagination integration is explicitly out of scope and is a compatibility limitation for hospitals exceeding that cap.
- Added optional UUID to create requests. When supplied, the existing globally unique UUID supports same-payload retry returning the existing staff row; reusing that UUID for a different payload, deleted record, or another tenant returns conflict. Requests without UUID remain backward compatible but are not retry-idempotent. No phone/email/name uniqueness was inferred because no duplicate business rule is established.
- Retained soft deletion. Deleted staff are excluded from list/page/detail and remain in the database with historical foreign references intact.
- Added `StaffControllerTests` for create/retry/conflict, read/update/soft-delete/history, tenant-scoped page/search/filter/sort, cross-hospital read/update/delete denial, accounts/unauthenticated denial, pagination validation, department tenant validation, request validation and client hospital ID non-authority.

#### Deliberate blockers

- Staff-to-account/membership association was not added: current `StaffMember`/V9 schema has no such relation, existing role/job-title values are distinct from membership roles, and no staff login provisioning policy exists. No accounts or credentials are created and no membership role is granted.
- Resource-level staff audit was not added: existing generic `SecurityAuditEvent` cannot preserve hospital UUID, staff UUID/ID or operation type. An additive audited design needs a migration and retention/actor policy. No misleading audit event was emitted.
- Duplicate phone, email, registration number or person matching was not added; no uniqueness policy exists. UUID-based idempotency is available only when a caller supplies the optional correlation UUID.

#### API and schema

- Existing routes and methods are unchanged. Added `GET /api/staff/page`; `POST /api/staff` accepts optional `uuid` additively. No schema/migration was required because `staff.uuid` is already unique and existing fields support the filters.
- Tenant always comes from `AccessContext` and active request membership. Client `hospitalId` is not read by the DTO/service. Department filter and assignment both resolve against the authenticated tenant.

#### Test command and result

The first invocation was malformed by PowerShell/Maven argument parsing and stopped in 1.218 seconds before compile: `Unknown lifecycle phase ".test.profiles=test"`, exit 1, tests executed 0. It was corrected once; no repeated compilation attempt was made after the compiler failure.

Corrected command:

`mvn -s "C:\Users\trupt\26_11_3_HMS2\backend\target\phase532-maven-settings.xml" "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" '-Dcaresync.test.profiles=test' -f backend\pom.xml '-Dtest=StaffControllerTests,StaffCreateRequestTests,StaffCreateRequestMapperTests' test`

Exit code: 1. Maven used `C:\Program Files\Java\jdk-21.0.12`, copied test resources, then failed in `testCompile` while compiling 40 test sources. Maven reported `Fatal error compiling: C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository\com\h2database\h2\2.4.240\h2-2.4.240.jar`. The exact nested Java exception was not printed because this single command did not include `-e`; no further Maven run was made. Prior controlled diagnostics document javac's `AccessDeniedException` from `WindowsLinkSupport.getRealPath` during ZIP filesystem cleanup, but this run's inner exception is not independently confirmed from its output. Surefire did not start: 0 tests passed, 0 failed, 0 errors, 0 skipped. Main compilation reported all classes up to date, so the changed main source was not recompiled in this attempt.

Full command output: `%TEMP%\caresync-staff-focused-tests-corrected-20261128.log`.

#### Status

Staff Management status: `PARTIALLY_IMPLEMENTED` / `IMPLEMENTED_TESTS_MISSING`. Pagination, tenant and service role checks, UUID retry, and soft-delete filtering are implemented in source but uncompiled/unverified. Account association and resource-level audit remain blocked as above. The legacy list cap requires an eventual online client pagination decision before claiming full compatibility. Do not mark `COMPLETE_AND_TESTED` until reliable compilation and focused passing tests are available.

Post-attempt review note: after Maven stopped in `testCompile`, source review found and removed a duplicate `Pattern` import in `StaffDtos.java`; this is a source-only correction and has not been compiled. Focused test setup was also made non-destructive to the shared H2 test context by removing blanket table deletion and using unique synthetic hospital/account identifiers. These review edits happened after the failed Maven attempt and remain uncompiled/unverified. `git diff --check` is the only post-edit automated check.

### Maven retry outcome after Staff checkpoint (2026-11-28)

One focused rerun was made with the same isolated repository and Oracle JDK 21.0.12, adding `-e`:

`mvn -e -s "C:\Users\trupt\26_11_3_HMS2\backend\target\phase532-maven-settings.xml" "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" '-Dcaresync.test.profiles=test' -f backend\pom.xml '-Dtest=StaffControllerTests,StaffCreateRequestTests,StaffCreateRequestMapperTests' test`

Exit code 0; Maven `BUILD SUCCESS`. Main and test compiler goals both said `Nothing to compile - all classes are up to date`; Maven did not invoke javac in this successful run. Surefire executed 12 tests: `StaffControllerTests` 5/5, `StaffCreateRequestTests` 5/5, `StaffCreateRequestMapperTests` 2/2; total 12 passed, 0 failed, 0 errors, 0 skipped. H2 was in-memory (`caresync-staff-controller-test`); the test profile disabled Flyway. No database migration or external DB connection occurred.

The target class files were newer than the source files inspected after the run, and Surefire executed the StaffControllerTests class. This demonstrates that the focused tests ran against the current on-disk class outputs, but this Maven invocation itself did not freshly compile them. The prior compiler invocation failed while closing H2's archive after writing class outputs; therefore the JDK/Javac `AccessDeniedException` remains a risk for the next fresh compilation. Do not interpret the successful no-op compiler goals as a root-cause fix. The defect remains classified as a compiler archive-cleanup/Windows `toRealPath` problem from the earlier exact stack evidence; fresh-compile reliability is unresolved.

Full output: `%TEMP%\caresync-staff-focused-tests-e-20261128.log`. No source, POM, migration, frontend, database or JDK changes were made for this retry. The only user-level cache access was read-only file-mirror resolution into the existing isolated repository. No second build will be attempted in this checkpoint.

## Laboratory implementation follow-up â€” 2026-11-28

Status: `PARTIALLY_IMPLEMENTED` (source changes present; current edits are not freshly compiled or verified).

### Source inspection and changes

- Existing routes remain compatible: `GET/POST /api/lab/tests`, `PUT/DELETE /api/lab/tests/{id}`, `GET/POST /api/lab/orders`, and existing numeric-ID lifecycle POST routes.
- Added tenant-scoped `GET /api/lab/tests/{id}`, `GET /api/lab/orders/{id}`, and `GET /api/lab/orders/page?page=&size=&status=`. The paginated route returns the shared `PaginationResponse` shape (`items`, `page`, `size`, `totalElements`, `totalPages`); page size is capped at 100. The original list remains a JSON array.
- Existing order-list status filtering now delegates to a tenant-scoped repository query instead of loading all hospital rows and filtering in memory. Pagination also uses tenant and non-deleted predicates with stable orderedAt/id sorting.
- Result submission is serialized by the existing pessimistic order lock. An identical result retry is now idempotent. A different result set after a result exists returns a conflict instead of deleting/replacing the stored result rows. An approved amendment/history workflow remains necessary before corrections can be supported.
- No migration or migration execution was performed.

### Security and integrity findings

- `AccessContext.hospitalId()` remains the only hospital scope for lab queries. Order lookup, list and page queries include that scope. Patient, doctor, visit and test references are resolved using the authenticated hospital scope.
- Existing SecurityConfiguration role matchers remain unchanged. Lab read access includes ADMIN, HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, LAB_TECHNICIAN and DOCTOR; test/order writes and lifecycle mutations remain restricted by the existing explicit matchers.
- Order lifecycle methods remain transactional and use `findForUpdate` (pessimistic write lock). This serializes lifecycle/result mutations per order.
- No cancellation route or cancellation policy exists; no cancellation behavior was invented.
- No immutable result revision/history table exists. Differing result correction is blocked; historical correction and approval policy remain unresolved.

### Flutter contract finding (read-only)

`frontend/lib/data/database/daos/hms_dao.dart` creates local lab orders with display labels/local order number and enqueues a create payload that omits required backend `patientId` and `testId`. The remote result operation calls `/api/lab/orders/{localOrderNo}/results` and sends `parameters` rather than the backend's numeric-ID route and `results` DTO. Server creation currently generates its own `LAB-...` number. Resolving these identity/payload mismatches requires an approved frontend/outbox contract change or an explicit backend compatibility design; no such change was made, and display names were not used to infer patient/test identity.

### Test attempt and limitation

Command: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=BusinessApiTests' test`

Exit code: 0; Maven reported 10 tests, 0 failures, 0 errors, 0 skipped. H2 in-memory test context only. However, Maven reported `Nothing to compile - all classes are up to date` for both `compile` and `testCompile`. The executed 10 tests therefore ran previously compiled outputs; the newly changed Java and test source were not freshly compiled. These results are regression evidence for the pre-existing compiled implementation only and do not verify the present changes. Do not mark Laboratory complete/tested until a reliable fresh compilation and focused test run succeeds.

Changes for this follow-up are confined to LabController, LabService, LabOrderRepository, and additions to the existing BusinessApiTests source, plus this documentation entry. No Flutter, configuration, migration, or database file was modified. Existing user changes remain in the worktree.

## Pharmacy implementation follow-up — 2026-11-28

Status: `PARTIALLY_IMPLEMENTED`; the focused command passed against existing compiled outputs, but this Maven invocation did not compile source and cannot certify the current source changes.

### Implementation and API

- Preserved existing routes and array response contracts.
- Added `GET /api/pharmacy/medicines/{id}`, `GET /api/pharmacy/medicines/page?query=&category=&page=&size=`, and `GET /api/pharmacy/batches/{id}`. Page envelope uses shared `PaginationResponse`; page size is limited to 100.
- Medicine search, category-string filtering, detail, page stock aggregates, batch detail, and all prior collection queries use authenticated `AccessContext.hospitalId()`. Added explicit `AccessContext.requireAnyRole(ADMIN, HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, PHARMACIST)` checks to each public Pharmacy service operation, matching the existing route role set and protecting direct service calls.
- Duplicate active medicine variant checks are case-insensitive by name/form/strength and serialized by a hospital row lock. Existing database exact-variant unique constraint remains in place. Category remains a string property; no category master entity/route exists.
- Batch receive now locks the hospital-owned medicine before lookup/create/update of a batch, serializing first receipt of the same batch and preventing concurrent duplicate-batch insertion through this service. It rejects a future manufacture date or a manufacture date on/after expiry. Batch metadata update/delete routes were not added because existing dispensing and adjustment history references the batch and no correction policy exists.
- Adjustment and dispensing histories remain append-only through current APIs; no cancellation/reversal route exists. No reversal policy was invented.

### Dispensing idempotency and transaction safety

- Added optional `idempotencyKey` UUID to the dispense request for backward-compatible clients. Key scope is hospital-wide. The service takes a hospital row lock before checking/claiming a key; it compares a SHA-256 canonical request fingerprint. Same key/same payload returns the existing dispensing; same key/different payload returns conflict.
- For keyed operations, the dispensing reservation is flushed before inventory is changed. Reservation, batch decrements, dispensing items and total are committed in the same transaction; insufficient stock or later failures roll back the reservation and stock changes. Requests without a key retain legacy behavior and do not have duplicate-request protection.
- Existing batch pessimistic locks remain. The guarded decrement still requires sufficient quantity and a batch expiry after today. Multi-medicine requests now acquire medicine/batch locks in medicine-id order to reduce lock-order deadlocks.
- Existing adjustment operations lock the target batch and reject negative stock. Adjustments record reason, account actor and timestamp. Dispensing records actor and item price/tax snapshots. Batch receipt history is not separately ledgered; receiving an existing batch can update its current purchase/MRP values, so historical receipt-cost reconstruction is not supported.

### Migration

Added, but did not execute, `V18__add_pharmacy_dispensing_idempotency.sql`. It adds nullable `idempotency_key UUID` and `request_hash VARCHAR(64)` to `dispensings`, a check requiring both fields null or both populated, and a unique `(hospital_id, idempotency_key)` index. Legacy rows remain null and untouched. PostgreSQL SQL was source-reviewed only; no PostgreSQL execution or migration test occurred. V13-V17 were not edited.

### Flutter/API compatibility and policy blockers

Read-only frontend search found remote reads for `/api/pharmacy/medicines`, medicine batches, suppliers and stock adjustments. No outgoing online dispensing/stock write path was found in the inspected remote repository. Existing local-first workflows remain unmodified. An online client must generate and persist a stable idempotency key before retrying a dispense if it needs retry deduplication. Prescription-required versus counter-sale rules, dispensing reversal/stock restoration, batch receipt history, and immutable medicine/batch corrections need pharmacy stakeholder policy before adding behavior.

### Focused test attempt

Command: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=BusinessApiTests' test`

Exit code: 0. Surefire reports 12 tests, 0 failures, 0 errors, 0 skipped. The run includes `pharmacyCatalogIsPagedAndDispensingIdempotencyPreventsRepeatedStockDeduction` and `concurrentPharmacyAdjustmentsCannotDriveBatchBelowZero`, as well as the existing concurrent oversell, shortage/rollback, expiry, and prescription-reference cases. H2 in-memory profile was used; `spring.flyway.enabled=false`; no migration was executed. Both Maven compiler goals reported `Nothing to compile - all classes are up to date`. The test class files contain the two added test methods, but the provenance/current-source correspondence of existing compiled outputs was not established. Therefore no fresh source compilation occurred and these results are not treated as verified evidence for the present edits.

No full backend suite, PostgreSQL migration execution, production/Neon access, frontend change, or persistent database operation occurred. V18 remains pending. Do not mark Pharmacy `COMPLETE_AND_TESTED` until reliable fresh compilation, focused verification, PostgreSQL migration validation, and client idempotency-key integration are addressed.

### V18 deployment precondition

Source inspection of V1-V17 found no migration creating `public.dispensings` or the other Pharmacy tables; current Pharmacy entities rely on deployment schema bootstrap/Hibernate-managed schema. V18 therefore assumes an existing `public.dispensings` table and documents that prerequisite in its SQL. A fresh Flyway-only deployment cannot apply V18 until an approved Pharmacy baseline schema exists. No local or production schema was inspected to prove the table exists, so migration applicability is a deployment blocker. Rolling back V18 would drop the index/check/columns and thereby remove idempotency metadata, while leaving dispensing rows intact.

## Billing & Payments follow-up (2026-11-28)

Status: `PARTIALLY_IMPLEMENTED`; Billing source changes were made, but the focused Maven build failed before test compilation/execution because javac could not access an archive in the isolated local repository.

### Existing behavior and additions

- Existing invoice creation calculates amounts in integer paise with `BigDecimal` and `HALF_UP`, detects overflow, and retains the existing request contract. Patient, visit, admission, invoice, and payment operations use the authenticated hospital context. Payment and cancellation lock the hospital-owned invoice row.
- Added paged invoice search at `GET /api/billing/invoices/page?query=&status=&invoiceType=&page=&size=` while preserving `GET /api/billing/invoices` as an array route. Added payment history `GET /api/billing/invoices/{id}/payments` and payment detail `GET /api/billing/payments/{id}`. Existing routes remain.
- Added service-level checks for the existing Billing role set: ADMIN, HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, and ACCOUNTS. Platform SUPER_ADMIN is not included.
- Payment requests accept an optional UUID `idempotencyKey`. Older clients and three-argument Java request construction remain supported. After locking the invoice, an identical keyed retry returns the invoice response without inserting another payment; changed mode, amount, or reference with the same key conflicts. A unique `(invoice_id, idempotency_key)` constraint is a database backstop. Calls without a key retain existing behavior and cannot be deduplicated.
- Added, but did not execute, `V19__add_payment_idempotency.sql` with a nullable UUID column and unique invoice/key index. V1-V18 contain no Billing table creation, so this migration assumes `public.invoice_payments` already exists. No local or production schema was inspected to prove that precondition; a fresh Flyway-only environment is not established as deployable.
- Catalog price/tax and invoice line tax checks reject negative/non-finite inputs. Money remains integer paise. No server-side pricing source was introduced because no approved catalog-to-invoice pricing policy was found.

### Policy, audit, and compatibility limits

- Invoice item description, identity, price, and tax remain client-supplied. Finance must approve price authority, snapshots, tax, discounts, and rounding rules before that contract changes.
- No refund/reversal workflow exists. Existing cancellation remains blocked after any payment. No financial policy was invented.
- Payment rows retain receiver account and timestamp, but there is no complete immutable event with hospital/resource/action and amount changes. Complete financial auditability is not claimed.
- Read-only Flutter inspection found invoice creation sends a local invoice reference and omits required patient ID. Payment uses local invoice number in the route and a payload (`paidPaise`/status) incompatible with the backend's numeric invoice route and `paymentMode`/`amountPaise`. No frontend change or compatibility route was made. Stable server/local identity acknowledgement is required before online Billing writes are compatible.
- Clients needing retries must persist and resend the same UUID idempotency key and request. Flutter was not changed to supply this key.

### Verification attempt

Command: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=BusinessApiTests,BillingServiceTests' test`

Environment: Oracle JDK `21.0.12`; Maven `3.9.16`. Maven began fresh compilation of 256 sources and exited 1 before test compilation or execution:

`Fatal error compiling: C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository\org\springframework\boot\spring-boot-starter-micrometer-metrics\4.1.2\spring-boot-starter-micrometer-metrics-4.1.2.jar`

This attempt did not print the underlying javac exception. Tests executed: 0; passed: 0; failed: 0; errors: 0; skipped: 0. No retry was performed. This does not verify current Billing source. Full suite was not run.

Billing changes in this follow-up include controller, DTO, Payment entity, invoice/payment repositories, service, Billing test sources, new unexecuted V19, and this progress entry/API inventory entry. No Flutter source, database, JDK configuration, POM, or V18 migration was changed. No migration was executed.

## Reports & Dashboard follow-up (2026-11-28)

Status: `PARTIALLY_IMPLEMENTED`; requested report/dashboard source work is present, but no fresh compilation or runtime verification completed because javac failed while opening an archive in the isolated Maven repository.

### Existing contract and implementation

- Preserved `GET /api/reports/dashboard/stats?date=YYYY-MM-DD`, `/summary`, `/revenue`, and `/stock-alerts`. The newer online Hospital Admin dashboard already consumes patient, doctor, staff, appointment totals, recent five appointments, and status counts. The existing `DashboardScreen`/`HmsRemoteRepository` contract also reads OPD visits/patients, IPD admissions, bed occupancy, payment revenue, pending lab orders, and low-stock medicine counts; those fields were missing from the backend response.
- Added the legacy dashboard fields additively: `todayOpdPatients`, `todayOpdVisits`, `currentAdmissions`, `todayRevenue`, `todayRevenuePaise`, `bedOccupancy` (`totalBeds`, `occupiedBeds`, `availableBeds`, `occupancyPercentage`), `pendingLabTests`, and `lowStockMedicines`. Existing newer fields remain unchanged.
- Appointment statistics/recent rows remain bounded and tenant-scoped. OPD counts use authenticated hospital UUID and only permit legacy numeric-hospital fallback when the UUID is null; the patient is joined and must belong to that hospital and remain unarchived/not deleted. IPD counts require the admission hospital UUID plus same-hospital patient, bed, and visit relationships. Bed counts group authoritative `BedStatus` and verify bed/room/ward hospital IDs. Low-stock data uses active non-deleted hospital medicines and unexpired hospital-owned batches through a database-side aggregate. Pending lab count retains the existing `pending`, `collected`, `processing`, `resulted` status definition.
- Financial summary and dashboard revenue now sum persisted `Payment.amountPaise` rows joined to non-deleted invoices scoped to the authenticated numeric hospital ID. Daily revenue groups those payment rows by the configured local date using PostgreSQL `AT TIME ZONE`; it does not use invoice totals or `Invoice.paidPaise` as collections.

### Timezone, authorization, and compatibility

- `HospitalReportingContext` resolves timezone from the authenticated tenant's Hospital UUID. Dashboard and report day windows use `[local midnight, next local midnight)` converted to instants; `ZoneId` handles DST changes. Date ranges remain limited to 366 inclusive calendar days and reject reversed ranges; `LocalDate.MAX` is rejected to prevent boundary overflow.
- A missing or invalid hospital timezone returns a conflict explaining that it must be configured. This avoids a server-UTC fallback. Hospitals without timezone configuration must set it using the existing hospital timezone API before using date-based reports. The supplied Flutter calls currently derive their date on the device; they must supply the hospital-local date when device and hospital zones differ. Frontend files were not changed.
- Report service methods now enforce the existing route role sets directly. Dashboard remains restricted to hospital administrators (HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, ADMIN). Summary/revenue/stock alerts retain their configured ADMIN, HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, ACCOUNTS set. Platform SUPER_ADMIN is not implicitly allowed.
- The legacy offline-first dashboard fallback remains untouched. The backend does not add ward/admission trends, detailed OPD or laboratory status distributions, expiring-batch summaries, or other unrequested policy-specific metrics. Read access is not recorded in a hospital/resource audit log.

### Query and migration review

- Replaced stock-alert batch entity materialization with a hospital-scoped medicine/batch aggregate that returns only low-stock medicines. Existing invoice summary aggregate remains bounded at the database. Appointment/OPD/IPD/bed counts are database aggregates; recent appointments fetch their related patient and doctor/account in one bounded query.
- Added a PostgreSQL native daily-payment grouping query using known entity table/column mappings (`public.invoice_payments`, `public.invoices`, `paid_at`, `amount_paise`, `hospital_id`, `is_deleted`). This SQL was source-reviewed only; PostgreSQL execution and migration/deployment validation were not performed. Large aggregate snapshots are read-only and do not provide a cross-query transactional snapshot guarantee beyond the configured transaction isolation.
- No migration was added or executed. V13-V19 were not modified as part of this reports work.

### Tests and build attempt

Added/updated source tests for hospital-local midnight, DST day boundaries, missing timezone failure, authentication and role denial, tenant-scoped dashboard totals, OPD/IPD/bed metrics, cross-hospital financial aggregation, invalid date ranges, and payment-record revenue. Existing empty-dashboard and appointment-summary tests remain.

Command: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=HospitalDashboardControllerTests,BusinessApiTests' test`

Oracle JDK `21.0.12`; Maven `3.9.16`. Maven started fresh javac compilation of 257 source files and exited 1 before tests:

`Fatal error compiling: C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository\org\springframework\boot\spring-boot-starter-micrometer-metrics\4.1.2\spring-boot-starter-micrometer-metrics-4.1.2.jar`

Exit code: 1. Tests executed: 0; passed: 0; failed: 0; errors: 0; skipped: 0. No retry and no full suite run. `git diff --check` completed without whitespace errors; Git printed existing line-ending warnings. The source additions and PostgreSQL SQL remain uncompiled/unexecuted.

Changed for this module: report service and DTO, dashboard service, new `HospitalReportingContext`, invoice/OPD/IPD/bed/medicine repositories, report and Business API test sources, and this progress/API inventory documentation. No Flutter source/configuration, migration, database, Maven POM/cache, or JDK settings were changed.

Reports decision pending: bed occupancy currently counts every bed whose bed, room, and ward hospital IDs match, regardless of whether its room or ward is inactive. The UI calls this total bed inventory, but whether inactive facilities should be excluded from usable/available counts needs stakeholder confirmation. Current pending-lab metrics intentionally reuse the existing open-status set including resulted; confirm whether that matches operational reporting policy.

## Hospital Settings follow-up (2026-11-28)

Status: `IMPLEMENTED_TESTS_MISSING`; source changes and focused test cases are present, but Maven compilation remains blocked by the previously documented javac archive failure. No runtime behavior is claimed as verified.

### Existing implementation and changes

- Existing APIs remain: `GET /api/v1/hospitals/me`, `PATCH /api/v1/hospitals/me/time-zone`, public approved-hospital list/lookup, and platform registration review routes.
- Added `PATCH /api/v1/hospitals/me` for partial hospital profile updates (`name`, `address`, `phone`, `email`) and retained the existing profile response DTO. Null/omitted fields preserve stored values; blank optional contact values clear those values; blank hospital name is rejected. Hospital code, type, tax ID, status, hospital UUID, and public hospital ID cannot be changed by this request. The response continues to omit tax ID and internal UUID.
- Both profile and timezone updates use the authenticated `TenantContext.hospitalUuid` and a pessimistic hospital-row lock. The public numeric hospital ID is checked for consistency with that tenant context and never selects the target. Read access requires an active membership; writes require HOSPITAL_SUPER_ADMIN, HOSPITAL_ADMIN, or ADMIN membership. Platform SUPER_ADMIN is denied. Existing timezone validation remains based on Java IANA `ZoneId` values, with UTC explicitly allowed; invalid zones return 400. Reporting obtains the same persisted hospital timezone and rejects missing/invalid configuration rather than falling back to server timezone.
- No schema change was necessary: `time_zone` is already part of V5. No migration was edited or executed.
- Flutter `SettingsScreen` stores operational settings locally through Drift, and `HospitalApiClient` currently reads the online profile but has no profile-update call. Frontend files were not changed. Appointment, OPD/IPD, facility, notification, and report operational settings have no established backend persistence policy; they remain blocked pending product-owner decisions.

### Audit and concurrency limitations

- The current `security_audit_events` schema contains only event type, account ID, and timestamp. It cannot identify hospital UUID, target resource, or changed fields. The existing timezone event is therefore actor/time-only; this work did not add a similarly incomplete profile-update audit event. A complete settings audit trail requires an approved additive schema and policy decision. Until then, resource-level settings audit requirements are not met.
- Pessimistic row locking serializes profile and timezone writes for a hospital. It does not add optimistic versioning or expose concurrent-change metadata to clients.

### Added test coverage (source only)

- Added MockMvc cases for profile partial update and persistence, omitted/null field preservation, blank optional clearing, invalid/empty payloads, doctor/platform-admin/unauthenticated denial, and authenticated-hospital binding despite a client-supplied public ID field.
- Existing tests cover profile retrieval isolation/platform denial/suspended hospital and timezone valid/invalid persistence. Existing dashboard tests cover missing timezone behavior and reporting timezone boundaries/DST.
- No new migration or database operation occurred. Focused test command attempted once: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=HospitalManagementControllerTests,DepartmentControllerTests,HospitalDashboardControllerTests' test`. Environment: Oracle JDK 21.0.12 (Oracle Corporation), Maven 3.9.16. Maven entered `maven-compiler-plugin:3.15.0:compile` and started compiling 258 sources with javac release 21, then failed with exit code 1: `Fatal error compiling: C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository\org\springframework\boot\spring-boot-starter-micrometer-metrics\4.1.2\spring-boot-starter-micrometer-metrics-4.1.2.jar`. Compilation did not complete; test compilation and execution were not reached. Tests executed: 0; passed: 0; failed: 0; errors: 0; skipped: 0. No retry was performed.

### Remaining blockers

- Focused fresh compilation/test run is required before this can be marked `COMPLETE_AND_TESTED`.
- Flutter does not yet send online profile updates; UI integration was out of scope and forbidden in this task.
- Operational setting ownership/defaults and a complete hospital/resource audit schema require stakeholder decisions. No policies were invented.

## Super Admin module follow-up (2026-11-28)

Status: `IMPLEMENTED_TESTS_MISSING`. Existing registration review/provisioning and platform security are implemented in `HospitalController`, `HospitalManagementService`, `HospitalRegistration`, `MembershipService`, `SecurityConfiguration`, and `TenantContextFilter`. Platform hospitalization read APIs were added in this follow-up, but no fresh compilation or runtime test completed because of the existing Maven/Javac archive failure.

### Existing provisioning and authorization

- Public registration remains `POST /api/v1/hospital-registrations`. The request validates required identity fields, normalizes the admin username to lowercase, hashes the submitted password, stores only the password hash for pending registration, and rejects duplicate existing/pending usernames. A database unique reservation prevents duplicate pending usernames under races.
- Platform review remains `GET /api/v1/platform/hospital-registrations`; only active recent pending submissions are listed. Approval and rejection are `POST /api/v1/platform/hospital-registrations/{registrationId}/approve` and `/reject`. These routes are protected by the `/api/v1/platform/**` SUPER_ADMIN matcher and service-level `SUPER_ADMIN` plus null-hospital-ID checks.
- Approval locks the registration row, enforces PENDING/unexpired state and account username uniqueness, takes a sequence-backed 12-digit ID, approves the existing Hospital, creates its initial `HOSPITAL_SUPER_ADMIN` AuthAccount and active HospitalMembership in the same transaction, records membership provisioning, clears pending password hash/reservation, and saves platform audit event. Repeated approval returns conflict. Rejection locks the registration and atomically marks both registration and hospital REJECTED, records reviewer and time, clears the hash/reservation, and rejects subsequent decisions. Existing rollback test verifies hospital, registration, account, membership and approval audit are rolled back if audit persistence fails.
- Account creation exists only for the initial hospital administrator as part of approval. `MembershipService.provisionHospitalSuperAdmin` checks the account role and hospital ID agree with the approved hospital and rejects already-linked accounts. It creates an ACTIVE membership with HOSPITAL_SUPER_ADMIN role and actor audit. No separate platform account-management API exists; credential delivery and subsequent onboarding policy remain undecided.
- Platform SUPER_ADMIN is explicitly blocked by `TenantContextFilter` from hospital business routes and has no hospital membership. Existing `AuthControllerTests.platformSuperAdminCannotAccessClinicalOrLegacyBusinessEndpoints` and IPD denial tests provide source-level verification for clinical boundaries. Platform route namespace is explicit; no generic cross-tenant clinical access or support/break-glass route was added.

### Platform hospital list and details added

- Added paginated, optional-status-filtered `GET /api/v1/platform/hospitals` and `GET /api/v1/platform/hospitals/{hospitalUuid}`. Page size is capped at 100, invalid status/pagination is rejected, and service-level platform role checks repeat the matcher boundary. Response DTO includes UUID/public ID, name/code/type/status, contact/address, timezone, and created time; it omits tax ID and authentication data.
- Existing public `GET /api/v1/hospitals` remains an approved-hospital selection list and does not expose hospital UUID. No existing routes were replaced.
- No activation/deactivation endpoint was added. `HospitalStatus` supports SUSPENDED and `Hospital.suspend()` exists, but no platform lifecycle API or reactivation method exists. Account suspension/token invalidation, data retention, billing impact, and reactivation criteria are policy decisions. Hospitals are never physically deleted by this module.

### Audit and migration review

- Approval/rejection resource, outcome, reviewer ID, and timestamp are persisted on HospitalRegistration (`status`, `reviewedByAccountId`, `reviewedAt`) and associated to its hospital UUID. The generic security event stores only event type/account/time and lacks registration/hospital UUID fields. Submission has no authenticated actor; expiration is automated and has a null reviewer. This is partial traceability, not a complete resource-attributed audit trail.
- No migration was required or changed; V13–V19 remain untouched and no migrations were executed.

### Tests and environment

- Added source cases for platform hospital listing/detail/status/pagination, safe response fields, role/unauthenticated denial, repeat approval/rejection conflict, and reviewer attribution. Existing tests already cover registration validation, duplicate username including concurrent submit, unique 12-digit ID collision, approval rollback, account/membership provisioning, rejected registration, expiry, approval role denial, and platform denial of clinical APIs.
- Focused command attempted once: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=HospitalManagementControllerTests,AuthControllerTests,IpdControllerTests' test`. Oracle JDK 21.0.12 / Maven 3.9.16. Maven began compiling 259 sources and failed with BUILD FAILURE (exit code 1) at the compiler plugin: `Fatal error compiling: C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository\org\springframework\boot\spring-boot-starter-micrometer-metrics\4.1.2\spring-boot-starter-micrometer-metrics-4.1.2.jar`. Tests executed: 0; passed: 0; failed: 0; errors: 0; skipped: 0. No retry and no full test suite.

### Remaining decisions

- Define activation/deactivation/reactivation behavior and consequences before implementing lifecycle endpoints.
- Define platform account onboarding and credential delivery policy before adding account-management APIs.
- Decide whether platform audit must store registration/hospital resource IDs and action context in a dedicated/additive schema.
- Resolve the compiler archive-access blocker, then rerun focused HospitalManagement, Auth, and IPD suites. No test is claimed as passed for this source revision.

## Membership and tenant isolation audit follow-up (2026-11-28)

Status: `IMPLEMENTED_TESTS_MISSING`; source-level corrections and focused test sources are present, but Maven fresh compilation remains blocked. No runtime result is claimed.

### Tenant identity and request lifecycle

- Bearer authentication reloads the current AuthAccount, checks active state, token version, current role, username, and token hospital ID against persisted account state, then calls `MembershipService.allowsAuthenticationOrRefresh`. Hospital sessions require an active same-account membership in an APPROVED hospital, active account, matching legacy numeric hospital ID, and equality between account role and membership role. Missing, inactive, revoked, mismatched, or unapproved membership is rejected at authentication/refresh. Platform SUPER_ADMIN sessions are accepted only with null hospital ID and no membership.
- TenantContextFilter resolves `TenantContext` from that membership row, not request data. Context carries account ID, membership UUID, canonical hospital UUID, public numeric ID, and membership role. It binds null before processing and in a `finally` block. `TenantContextHolder` is request-scoped. The filter tests include downstream exception cleanup, successful cleanup, sequential distinct principals, and missing-membership rejection; these sources were not run in this verification.
- No `@Async`, `CompletableFuture`, executor, `ThreadLocal`, or asynchronous tenant propagation implementation was found in production backend source. The scheduled hospital-registration cleanup is a system-wide job; it locks and processes expired pending registrations in its own transaction and does not consume request TenantContext.
- One membership per account is enforced by `uk_membership_account_single_hospital`, so hospital switching via multiple memberships is not supported. Login selects the hospital using the account’s persisted numeric ID and resolves its unique active membership. No client-supplied hospital ID is used by business APIs to override the authenticated membership.
- Legacy hospital accounts without a membership are rejected at login/refresh; V3 explicitly says it does not backfill. No automatic ownership inference or membership backfill was introduced. A hospital administrator can explicitly grant a membership only to an active, unlinked account whose persisted legacy hospital ID equals the authenticated hospital; foreign or platform accounts are rejected. Whether existing pre-membership accounts may be linked based only on that persisted numeric ID remains an operational identity-proof decision.

### Repository and service checks

- Static inspection of scoped lookup paths found UUID resources queried by `(id, hospital_uuid)` or legacy numeric resources queried by `(id, hospital_id)`; nested patient/doctor/visit/bed references are validated against the same hospital in the reviewed services. Appointment, OPD/IPD, patient, facility, pharmacy, lab, billing, membership, and doctor services use TenantContext/AccessContext checks or hospital-scoped repository methods. This is source review, not a proof that every repository call in every code path has been runtime exercised.
- Strengthened `TenantContext` with complete-identity and authenticated-principal match helpers. `AccessContext` and the existing per-module authorization helpers now fail closed when membership UUID, hospital UUID, active role, account, numeric hospital ID, or principal role do not match. OPD/facility numeric ID checks require a complete tenant context. Membership roles continue to be taken from the membership record.
- Platform Super Admin remains outside hospital TenantContext. TenantContextFilter blocks that role from hospital business endpoints; explicit platform endpoints are isolated under `/api/v1/platform/**` and service-checked. Existing tests cover Super Admin denial for legacy patient/business routes and IPD. Platform metadata endpoints do not expose clinical resources.

### Schema mismatch and additive migration

- V3 `ck_membership_role` allows HOSPITAL_SUPER_ADMIN, ADMIN, DOCTOR, NURSE, RECEPTIONIST, PHARMACIST, LAB_TECHNICIAN, ACCOUNTS, and STAFF, but omits HOSPITAL_ADMIN. Current `MembershipRole`, authorization services, and explicit admin-delegation rules support HOSPITAL_ADMIN. A production schema created from V3 therefore rejects a supported HOSPITAL_ADMIN membership write even though generated H2 schemas previously did not enforce that migration check.
- Added entity `@Check` with the supported membership roles and new unexecuted additive V20 `V20__allow_hospital_admin_membership_role.sql`, which widens `ck_membership_role` to include HOSPITAL_ADMIN while preserving the existing role values and all rows. V3 and V13–V19 were not modified. V20 has not been executed or validated against PostgreSQL; it assumes the V3 constraint name/source schema is present.

### Tests and verification

- Existing source tests cover missing membership login, inactive/revoked membership session invalidation, account/membership role alignment, cross-hospital membership reads and grants, cross-tenant UUID/numeric resource references across modules, platform Super Admin clinical denial, initial provisioning, and V3 no-backfill behavior.
- Added `AccessContextTests` for absent membership UUID, absent hospital UUID, absent role, principal/account mismatch, role mismatch, and valid tenant match. Extended `TenantContextFilterTests` for success-path cleanup, sequential principal isolation, missing-membership early rejection, and exception-path cleanup.
- Files changed for this audit: `common/AccessContext.java`; `tenant/TenantContext.java`; tenant-scoped checks in `appointment/service/AppointmentService.java`, `department/service/DepartmentService.java`, `doctor/service/DoctorProfileService.java`, `doctor/service/DoctorSchedulingService.java`, `hospital/service/HospitalManagementService.java`, `patient/service/PatientService.java`, `opd/service/OpdConsultationService.java`, `opd/service/OpdVisitService.java`, `opd/service/VitalsService.java`, and `facility/service/FacilityTenantAccess.java`; membership mapping constraint in `membership/entity/HospitalMembership.java`; new migration `db/migration/V20__allow_hospital_admin_membership_role.sql`; tests `common/AccessContextTests.java` and `tenant/TenantContextFilterTests.java`; and this progress document plus `CARESYNC_BACKEND_API_INVENTORY.md`.
- No data migration or database access occurred. Focused command attempted once: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=AccessContextTests,TenantContextFilterTests,MembershipControllerTests,AuthControllerTests,HospitalManagementControllerTests,IpdControllerTests,AppointmentControllerTests,DepartmentControllerTests' test`. Maven 3.9.16 / Oracle JDK 21.0.12. Maven reported `Nothing to compile - all classes are up to date` for main code, so no fresh main-source compile occurred. Test compilation started for 41 sources and failed with BUILD FAILURE (exit code 1): `Fatal error compiling: C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository\com\h2database\h2\2.4.240\h2-2.4.240.jar`. Tests executed: 0; passed: 0; failed: 0; errors: 0; skipped: 0. No retry or full suite run.

### Remaining risks

- V20 must be reviewed and applied through the approved deployment process before PostgreSQL can persist HOSPITAL_ADMIN memberships where V3 is in force; this task did not execute it.
- No PostgreSQL execution validates V20 or its compatibility with every deployed schema baseline.
- Multi-hospital accounts remain unsupported by the single-membership unique constraint; no switching policy or schema change was introduced.
- Legacy accounts lacking memberships remain locked out pending a verified backfill/onboarding policy; no guessed mappings were created.
- Tenant isolation status remains `IMPLEMENTED_TESTS_MISSING`, not `COMPLETE_AND_TESTED`, until fresh compile and focused tests pass.

## Clinical and security audit attribution review (2026-11-28)

Status: existing appointment history and per-record attribution are `IMPLEMENTED_TESTS_MISSING`; centralized audit attribution is `PARTIALLY_IMPLEMENTED`. Source review identified material schema gaps. No Java source or migration was changed because current audit tables cannot safely represent missing tenant, membership, resource, outcome, and correlation attributes.

### Existing audit architecture and write paths

- `security_audit_events` (V2) stores only event type, nullable account ID, and timestamp. It has no hospital, membership, resource, outcome, or request-correlation field and no database append-only enforcement. The repository has no ordinary API controller. Account-only rows cannot establish which hospital membership performed a hospital action.
- `AuthService` writes `LOGIN_SUCCESS`, `LOGIN_FAILED`, `ACCOUNT_LOCKED`, `REFRESH_SUCCESS`, `REFRESH_FAILED`, `REFRESH_REUSE`, `LOGOUT`, and `ACCOUNT_DEACTIVATED`. Auth methods are transactional; outcome is encoded in event type. Unknown usernames and unknown refresh tokens produce null actor IDs; known hospital accounts still omit hospital/membership. Unknown-token logout currently creates no event. The audit helper does not receive password or raw refresh-token values. No log-capture/redaction test ran.
- `membership_audit_events` (V3) records target membership, actor account, event type, and time. MembershipService writes provisioning, grant, role-change, and status events within its service transaction. The target membership implies a hospital, but actor membership is not recorded. No entity lifecycle guard or database append-only trigger was found.
- `doctor_profile_staff_link_audit_events` (V17) records hospital UUID, doctor UUID, staff ID, actor membership UUID, action, time, and reason. It is `saveAndFlush`ed within the mapping transaction; entity callbacks and a PostgreSQL trigger reject update/delete. It is the strongest reviewed standalone audit record.
- Appointment create, reschedule, and status changes write `appointment_events` in the same transactional service operation. The schema/entity include hospital UUID, appointment, actor membership, action, old/new status, and timestamp. Failure attempts and request correlation are not recorded.
- Patient create/update/status/archive writes account-only generic security events. Patient rows themselves store account authorship fields with hospital ownership. Same-payload create retry returns the existing patient without emitting another create event.
- IPD admission, transfer, nursing-note, treatment, and discharge rows persist account author IDs and hospital UUID. Cancellation writes `IPD_ADMISSION_CANCELLED` in the same class-level service transaction as admission and bed state changes, but its generic event omits membership, hospital, and admission resource identity. No cancellation audit-persistence-failure rollback test was found.
- OPD consultation and vitals rows store author account IDs with hospital UUID. Consultation updates preserve creator and update the last updater; OPD visit rows also have creator attribution. These are not standalone event histories.
- No centralized audit event writes were found in the reviewed Lab, Pharmacy, and Billing service mutation paths. The current implementation therefore does not provide cross-module event history for those operations.

### Security and transaction findings

- TenantContext is request-scoped and derived from authenticated membership; AccessContext checks that it matches the authenticated principal. Hospital events do not use client actor/hospital inputs. Existing generic audit writes discard the verified tenant/membership context. Platform SUPER_ADMIN has no hospital TenantContext; existing platform/auth events do not invent one.
- Reviewed business audit saves are in the same `@Transactional` methods as their business writes and exceptions are not caught or suppressed. A persistence failure should roll back the operation. Existing tests assert hospital approval and doctor/staff mapping rollback. These assertions were not freshly compiled in this checkpoint.
- Audited event payloads do not include clinical text, notes, medication details, payment references, passwords, access tokens, refresh tokens, or payment credentials. A complete logging scan and automated sensitive-value redaction test remain outstanding.
- Generic security and membership audit rows have no database-enforced append-only protection. Application routes do not expose them, but DB privilege separation was not inspected. V17's mapping audit table does have DB-level append-only enforcement.
- Security outcome is only partly represented by event-type names. Failed business writes are generally not recorded. No after-commit event mechanism was found in reviewed paths; where events exist, same-transaction persistence is used. No correlation ID is currently persisted. No common deduplication key exists; retry behavior is operation-specific.

### Schema direction and policy decisions

- V2 is insufficient for the requested attribution. Recommended additive V21 design: a dedicated append-only event ledger with nullable actor account/membership/hospital for anonymous, platform, or system events; action type; resource type/identifier; timestamp; outcome; and optional server-generated correlation ID. Hospital actor membership and hospital must be sourced from authenticated TenantContext and constrained as a same-hospital pair. Platform/system events leave membership/hospital null unless an actual tenant relationship exists. Resource identifiers come only from persisted server-side resources. Do not include request payload or clinical/financial details.
- V13–V20 remain unchanged. No V21 was created or executed in this review. Confirm event coverage and outcome semantics, append-only enforcement, and deployment baseline before implementation. Retention, access, export, correction/deletion exceptions, and legal/regulatory duties remain unresolved stakeholder policy questions; no policy was invented.

### Tests and verification

- Existing test sources cover auth lifecycle/replay (`AuthControllerTests`), membership events (`MembershipControllerTests`), doctor/staff audit persistence and rollback (`DoctorProfileControllerTests`), appointment event history (`AppointmentControllerTests`), IPD cancellation event count/idempotency (`IpdControllerTests`), patient audit presence (`PatientManagementControllerTests`), and hospital approval rollback (`HospitalManagementControllerTests`). No test source was added in this review.
- One focused command ran with Oracle JDK 21.0.12, Maven 3.9.16, and isolated repository `backend/target/phase6-patient-investigation-repository`: `mvn -o -s backend\target\phase532-maven-settings.xml "-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository" -f backend\pom.xml '-Dtest=AuthControllerTests,MembershipControllerTests,DoctorProfileControllerTests,AppointmentControllerTests,IpdControllerTests,PatientManagementControllerTests' test`.
- Maven reported `Nothing to compile` for both main and test sources, so this was not fresh compilation. Six Surefire reports written during the invocation show 76 tests: Auth 23, Membership 5, DoctorProfile 10, Appointment 10, IPD 15, PatientManagement 13; all reports show zero failures, errors, and skips. The final Maven process exit code was not captured by the tool session. Treat these as executed tests on existing compiled classes, not verification that current source compiles. No full suite ran; no retry was made.
- `git diff --check` was run after this documentation update. This review is not `COMPLETE_AND_TESTED`.

### Remaining work

1. Agree V21 ledger coverage, event outcome vocabulary, identifier encoding, server request-correlation generation, platform/system null-attribution rules, append-only enforcement, and deployment baseline.
2. Add a shared audit writer that accepts only verified TenantContext or explicit platform/system context, fails closed for missing/mismatched tenant context, and writes in the business transaction at prioritized clinical and financial mutation paths without payload data.
3. Decide whether generic security and membership audit tables need append-only enforcement; preserve their historical rows.
4. Add tests for correct account/membership/hospital/resource attribution, cross-tenant prevention, missing context, platform events, rollback on audit persistence failure, outcome handling, sensitive-value redaction, retry deduplication, and audit-row immutability.
5. Resolve fresh compilation environment verification before declaring changes tested.

## Consolidated cross-module integration review (2026-11-28)

Current classification: `PARTIALLY_IMPLEMENTED`; overall backend completion/production readiness is `BLOCKED`. Cross-module source review confirmed authenticated tenant context and scoped repository access across core hospital modules, transactional appointment/OPD/IPD flows, and aggregate reporting with hospital timezone. No narrow backend correction was made because current identified contract gaps belong to the legacy Flutter bed pull and migration/deployment baseline, while other actions require policy or schema decisions.

High-impact findings:

- Flutter bed reconciliation calls `/api/admissions/beds` and updates by legacy bed number; backend facility routes use `/api/v1/facilities/beds` and UUID-scoped facility identity. No legacy route was found. No Flutter edit or compatibility endpoint was added.
- V18 assumes `public.dispensings`; V19 assumes `public.invoice_payments`; V1�V20 do not create those tables. V15 also documents dependencies on pre-existing facility/visit tables. Fresh-install and upgrade migration baselines are not proven.
- `application-neon.properties` uses Hibernate `validate` and has Flyway disabled. No migration or database operation occurred. Deployment requires an explicit schema provisioning/application step.
- Lab and Billing use numeric backend IDs while some client workflows retain local identifiers and UUID aliases. Lab DTO expects `results`, and its order path is numeric; existing integration notes flag a local-order-number/`parameters` mismatch. Do not infer API compatibility without actual server acknowledgement mapping.
- Generic security audit lacks membership, tenant, resource, outcome, and correlation attribution. V21 remains a written proposal only.

Created `CARESYNC_BACKEND_COMPLETION_REPORT.md`; appended the same review to the API inventory and this progress file. The report marks no module `COMPLETE_AND_TESTED`: the latest focused Maven run reported `Nothing to compile` for main and test sources. Its six Surefire reports show 76/76 passes using existing compiled classes; final Maven exit code was not captured. No source, migration, config, database, or frontend file changed in this consolidation review.

The current worktree remains dirty as it was before this task; no branch switching, reset, stash, clean, commit, push, database access, or migration execution occurred. V13�V20 remain untouched; V21 was not created.

## Public registration vs central approval scope correction (2026-11-28)

Public Hospital Registration is current scope. Source inspection found a Flutter registration form in `login_screen.dart`, but its submit handler writes a local Drift hospital and local role accounts; it does not call the existing `HospitalApiClient.registerHospital()` method. The API client method has no production call site. Backend `POST /api/v1/hospital-registrations` returns HTTP 202 with a PENDING registration; submission persists hospital/registration and a BCrypt admin password hash but creates no account, membership, or operational session until SUPER_ADMIN approval. Duplicate admin usernames conflict; validation is 400; rate limiting is 429. Backend approval creates the approved hospital, server-generated public ID, HOSPITAL_SUPER_ADMIN account, and active membership in a transaction.

The central approval/rejection frontend dashboard is FUTURE_SCOPE, not a current-scope failure. The protected backend APIs remain intact. A controlled non-production test tenant can be provisioned through the normal public submission followed by approval by an authorized test SUPER_ADMIN; no bypass or automatic approval is needed. No such tenant/environment was created in this task. See completion report for contracts, screens, procedure, and readiness distinctions.

## 12-digit public Hospital ID scope clarification (2026-11-28)

Product decision: public ID is future-facing for display/lookup/verification only. Internal Hospital UUID is canonical. Do not require the public ID for registration/login or use it as authorization/tenant-resolution input. Preserve account-identifier/password authentication; derive current hospital scope from the server-resolved active membership and its Hospital UUID. Do not add migrations/constraints for future UI.

Important source discrepancy: current `HospitalLoginRequest` requires a 12-digit ID; `AuthService` compares it to the account's numeric hospital ID; `TenantContextFilter` resolves the active membership using `principal.hospitalId()`, and JWT authentication validates the legacy numeric claim. This does not match the clarified target. No auth/database/frontend source changed here. Treat this as an explicit implementation gap requiring a separately scoped code change and fresh authorization/tenant-isolation tests. Existing generated IDs/data remain preserved; no ID display/lookup UI is required for current workflows.

## Public registration and automatic activation — provider-blocked implementation checkpoint (2026-11-28)

### Current product scope

Public hospital registration followed by identity verification and automatic activation is current scope. The Central/Platform Super Admin approval dashboard and its frontend remain FUTURE_SCOPE and must not be a prerequisite in the target workflow. The 12-digit public Hospital ID remains future-facing for display/lookup/verification only; it is not a registration or login credential and is not a tenant authorization input. Hospital UUID and authenticated active membership remain the target tenant boundary.

### Source-verified current behavior

- The public Flutter registration form is `frontend/lib/features/auth/presentation/screens/login_screen.dart`, method `_submitCreateHospitalAndSuperAdmin`. It calls the local Drift `createHospitalWithDefaultStaff`, creates an `Active` local hospital, provisions multiple local role accounts, then signs into the local session. It has no call site to `HospitalApiClient.registerHospital`.
- The remote method exists in `frontend/lib/data/remote/hospital_api_client.dart` and posts to `POST /api/v1/hospital-registrations`; only its unit test calls it. It expects HTTP 202.
- `HospitalController.register` accepts the public request and returns HTTP 202. `HospitalManagementService.submit` creates a PENDING hospital and registration, stores a BCrypt password hash for the initial administrator, and records `HOSPITAL_REGISTERED`. It does not verify email/mobile and does not provision an account or membership.
- `HospitalManagementService.approve` requires a platform SUPER_ADMIN, allocates the public 12-digit identifier, activates the hospital, provisions a `HOSPITAL_SUPER_ADMIN` account and active membership, and marks registration approved. This is current backend behavior but conflicts with the clarified target workflow; its protected routes remain intact and its UI is FUTURE_SCOPE.
- No email/SMS sender, provider dependency, provider configuration, OTP/token verification service, or verification delivery workflow was found in backend source, resources, tests, or `backend/pom.xml`. No verification is being delivered. The current API response says `PENDING`; it does not say verification required or activation complete.
- Hospital login currently requires the 12-digit identifier (`AuthDtos.HospitalLoginRequest` / `AuthService.hospitalLogin`). That contradicts the clarified requirement that login use account credentials without the public ID. This related auth compatibility gap remains unimplemented pending a dedicated change and security tests.

### Status and blocker

Target workflow: public submission -> provider-backed email/mobile verification -> transactional automatic hospital activation and initial HOSPITAL_SUPER_ADMIN active membership -> account-credential login -> UUID tenant context. Current implementation status: PARTIALLY_IMPLEMENTED; automatic activation and identity verification are BLOCKED_BY_ENVIRONMENT because no delivery provider or configuration is available. No identity was verified, no hospital was automatically activated, and no claim of completion is made.

Do not add a fixed OTP, return an OTP/token in a production response, treat submission as verification, or activate unverified registrants. Provider choice, sender identity, credentials/configuration, delivery policy, and deployment secrets must be supplied before a real end-to-end verification flow can be enabled. After that, add a one-time, expiring, hashed challenge with attempt/resend bounds, replay protection, concurrency-safe transactional provisioning, and tests. Any persistence migration must be additive after V20 and remain unexecuted until separately approved. Do not alter V13-V20.

### Online/offline registration boundary

The local Drift flow remains offline-local and can create a local active hospital; it is not proof of a server registration or activation. The remote API currently creates a server PENDING registration, not an active tenant. No Flutter change was made because integrating this pending-only endpoint into the public form would present an unusable/non-target workflow as if online activation were available. Implement distinct server-submitted, verification-pending, and activated states only after the backend provider-backed contract exists; preserve offline local records and never mark an online registration active based on local state.

No source, migration, database, or frontend files were changed for this checkpoint. No migration was created or executed, and no database or production service was accessed. Tests were not run; compiler/JDK status remains whatever is recorded elsewhere in this progress report.

## Hospital login without the public Hospital ID — implementation checkpoint (2026-11-28)

### Current contract and behavior

- Public 12-digit Hospital ID is not a login credential and is not used to select/authorize a tenant. `POST /api/auth/login` accepts username and password. The legacy `POST /api/auth/hospital-login` DTO keeps `hospitalId` optional for request compatibility, but the value is ignored.
- Spring authenticates the account credentials, then resolves the account's active `HospitalMembership` and APPROVED hospital on the server. The issued hospital token carries the membership-derived Hospital UUID and membership UUID; tenant filtering re-resolves that context from the authenticated account and rejects claim/context mismatch. The legacy numeric Hospital ID is compatibility/display data only.
- Account status, password lockout, hospital APPROVED status, membership ACTIVE status, token-version checking, refresh-token rotation/revocation, and logout behavior remain in their existing flow. Platform `SUPER_ADMIN` stays platform-scoped and is not assigned a hospital tenant through login.
- The membership schema has a unique account relationship: multiple active hospital memberships are not supported by the current model. No hospital picker can select a different tenant. The backend account model authenticates by unique username; it has no independent email-login column. An email-shaped identifier works only when it is the account's username.
- The Flutter login form still includes the local hospital selector for offline Drift authentication. The online `BackendApiClient.login` sends username/password only. Online session establishment no longer compares the returned legacy ID with the local SQLite hospital ID or writes the remote ID as the local active hospital. Offline login and local hospital selection remain in the Drift path.
- The remote Flutter session accepts a response without a public numeric ID and uses the server response/session token. Existing public ID generation/lookup features are unaffected.

### Changed implementation files

Backend: `AuthDtos.java`, `AuthService.java`, `AuthAccount.java`, `AccessTokenService.java`, `BearerTokenFilter.java`, `MembershipService.java`, `TenantContextFilter.java`, `HospitalProfileResponse.java`, `HospitalManagementService.java`.

Backend tests: `AuthControllerTests.java`, `HospitalManagementControllerTests.java`, `TenantContextFilterTests.java`.

Flutter: `hospital_api_client.dart`, `online_hospital_session.dart`, `session_service.dart`, and the focused tests `hospital_api_client_test.dart`, `online_hospital_session_test.dart`, `login_test.dart`.

No migration was created or executed; no database, Neon, or production service was accessed. The current implementation preserves UUID and active-membership tenant resolution and accepts the optional field only for backward request compatibility.

### Verification evidence and limits

- Oracle JDK: Maven invocation used the existing documented isolated repository and Oracle JDK 21.0.12. Exact command: `mvn -o -s backend\target\phase532-maven-settings.xml '-Dmaven.repo.local=C:\Users\trupt\26_11_3_HMS2\backend\target\phase6-patient-investigation-repository' -f backend\pom.xml '-Dtest=AuthControllerTests,HospitalManagementControllerTests,TenantContextFilterTests,MembershipControllerTests' test`.
- Maven reported `Nothing to compile - all classes are up to date` for both main and test compilation. Therefore it did not freshly compile the changed backend sources/tests. Surefire reports written during the invocation show 58 executions: AuthControllerTests 27/27 pass, MembershipControllerTests 5/5 pass, TenantContextFilterTests 3/3 pass, HospitalManagementControllerTests 22 pass/1 fail (the assertion at line 285 expected `1`, observed `2`). These results used stale compiled classes and are not accepted as verification of the current edits. Fresh backend compilation and tests remain UNVERIFIED; no full backend suite was run.
- Flutter focused command: `flutter test test/unit/data/hospital_api_client_test.dart test/unit/auth/online_hospital_session_test.dart test/unit/auth/login_test.dart` exited 1: 14 passed, 9 failed, no skips. Hospital API and online-session cases passed; the login file also contains unrelated legacy local/demo credential assertions that failed in this invocation, and the new remote-login test initially exposed a test teardown race with background sync.
- After fixing that focused test's teardown race and removing `hospitalId` from its fake server response, `flutter test test/unit/auth/login_test.dart --plain-name "online credentials use server membership instead of local hospital selection"` passed 1/1. It asserts a null public ID is accepted and the local active-hospital setting remains unchanged.
- Targeted `dart analyze` was attempted for the three changed auth/client Dart files and their three focused test files. It produced no output for about 90 seconds and was interrupted; analyzer status is UNVERIFIED.
- `git diff --check` completed with line-ending warnings only; no whitespace errors were reported.

### Remaining verification and compatibility notes

Fresh backend source/test compilation is still required after the known Windows/JDK archive-access problem is resolved; do not rely on stale class files. Investigate the failing stale HospitalManagementControllerTests expectation separately. Review the nine failures from the broad Flutter login file as local/offline test fixtures and legacy assertions; they do not establish a defect in remote credential authentication. Keep platform admin boundaries, refresh/logout compatibility, inactive account/hospital/membership denial, membership cardinality, and cross-hospital denial in the next fresh backend run. No production readiness claim is made.

### Follow-up Flutter verification (2026-11-29)

Dedicated command `flutter test test/unit/data/hospital_api_client_test.dart test/unit/auth/online_hospital_session_test.dart` exited 0: 8 tests passed, 0 failed, 0 skipped. This confirms the two remote client/session test files independently of the legacy local login assertions. The separate focused missing-Hospital-ID login test also passed 1/1 as recorded above. Backend fresh compilation remains outstanding.

## Neon migration audit handoff — read-only SQL inspection prepared (2026-11-29)

Repository migration discovery found V1 through V20 as the latest numbered SQL migrations. No higher V migration was present. Local source evidence and prior search show V18 expects `public.dispensings` and V19 expects `public.invoice_payments`; the supplied Neon inspection output is required before classifying applied status or designing production remediation. V20 targets the `ck_membership_role` constraint from V3. No migration was edited or executed.

Created `backend/docs/database/NEON_READ_ONLY_SCHEMA_INSPECTION.sql` for execution by the user in the existing Neon SQL Editor. It uses catalog and SELECT queries to report database/schema identity, PostgreSQL version, relations, columns, constraints, indexes, sequences, triggers, functions, views, Flyway history table locations, required Pharmacy/Billing table presence, membership role checks, and exact row counts for selected business tables. It contains no DDL/DML and does not create objects. For each discovered Flyway history schema, the script includes the SELECT to retrieve history rows; substitute only the returned schema identifier in the commented query.

The local repository review remains source-level; production migration status, data, history, and PITR are not verified until the Neon SQL Editor results and recovery evidence are supplied. No database connection, write, or migration execution occurred. `git diff --check` completed with line-ending warnings only and no whitespace errors.
