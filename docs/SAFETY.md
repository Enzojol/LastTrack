# Safety properties and the tests that hold them

Last Track can shut down or sleep a Mac, and it can keep one awake with the lid closed. This page names each safety property, the test that fails when the property breaks, and the CI job that runs it. [SECURITY.md](../SECURITY.md) is the threat model; this page is the map from a promise to its proof.

`scripts/check-safety-doc.sh` (run by `make test-scripts`, so by CI) fails when a file or a test named below no longer exists, or when a CI job named below is not in `.github/workflows/ci.yml`. It checks that the names exist, not that the tests pass: the CI jobs do that.

`build-test` runs the Swift suite on Xcode 26 and `make test-scripts`; `build-test-xcode-27` runs the same on Xcode 27. The `swift test` suite runs entirely on test doubles: no test sends a real shutdown, sleep, restart or logout, and none writes a power setting.

| Property | Test file | Test | CI job |
|---|---|---|---|
| Cancelling the countdown disarms and never ends the day | Tests/LastTrackPolicyTests/PolicyTests.swift | userCancelDuringCountdownDisarmsAndNeverShutsDown | build-test |
| Cancelling the sleep countdown never sleeps | Tests/LastTrackPolicyTests/FeaturePolicyTests.swift | cancellingTheSleepCountdownNeverSleeps | build-test |
| A cancel from the panel disarms | Tests/LastTrackAppTests/AppStoreTests.swift | cancelFromThePanelDisarms | build-test |
| A cancel during the shutdown steps stops every step after it | Tests/LastTrackPowerTests/ShutdownTests.swift | aCancelDuringTheResetStopsEveryTierAfterIt | build-test |
| A cancel reaches the executor and stops a late helper | Tests/LastTrackAppTests/AppStoreTests.swift | aCancelDuringTheTiersReachesTheExecutorAndKillsALateHelper | build-test |
| The battery floor releases the lid-closed hold and recovers with hysteresis | Tests/LastTrackPolicyTests/PolicyTests.swift | batteryGuardReleasesBelowFloorAndRecoversWithHysteresis | build-test |
| The configured battery floor is the one used | Tests/LastTrackPolicyTests/PolicyTests.swift | batteryFloorFromSettingsIsUsed | build-test |
| A battery floor under 5 % is refused | Tests/LastTrackControlTests/ParityCommandTests.swift | aBatteryFloorUnderFiveIsRefusedWithItsRangeInBothLanguages | build-test |
| A battery that cannot be read releases the hold | Tests/LastTrackPolicyTests/PolicyTests.swift | anExistingBatteryThatCannotBeReadReleasesAfterThreeTicks | build-test |
| A serious thermal state releases the hold | Tests/LastTrackPolicyTests/PolicyTests.swift | thermalGuardReleasesWhenSeriousAndRecoversAtFairOrNominal | build-test |
| The lid-closed hold is released at its time limit | Tests/LastTrackPolicyTests/PendingPolicyTests.swift | theLidHoldIsReleasedAtTheTimeLimit | build-test |
| A scan that cannot see cancels a running countdown | Tests/LastTrackPolicyTests/PolicyTests.swift | aBlindScanCancelsARunningCountdown | build-test |
| An unreadable sessions folder is a blind scan | Tests/LastTrackScanTests/ScannerTests.swift | anUnreadableSessionsFolderIsABlindScanAMissingOneIsNot | build-test |
| The end action waits while a session waits, is uncertain or the scan is blind | Tests/LastTrackPolicyTests/FeaturePolicyTests.swift | notFinishedWhileASessionWaitsIsUncertainOrTheScanIsBlind | build-test |
| A scan that never answers still lets the guards run | Tests/LastTrackAppTests/AppStoreTests.swift | aScanThatNeverAnswersStepsThePolicyBlindSoTheGuardsStillRun | build-test |
| A stuck busy session becomes uncertain and holds the shutdown | Tests/LastTrackScanTests/BusyBackstopTests.swift | aQuietBusySessionBecomesUncertainAfterTheBackstop | build-test |
| An uncertain session never lets the countdown start | Tests/LastTrackPolicyTests/PolicyTests.swift | anUncertainSessionAfterWorkNeverLetsTheCountdownStart | build-test |
| The boot-time reset runs a fixed script once, for the owner's folder | Tests/LastTrackPowerTests/SudoersTests.swift | theBootResetPlistRunsTheFixedScriptOnceAtBootForTheOwnersFolder | build-test |
| The boot-time reset acts only when one of the app's own flags exists | Tests/LastTrackPowerTests/SudoersTests.swift | theBootResetScriptResetsOnlyWhenOneOfOurRealFlagsExists | build-test |
| A lid-closed record from another boot is dropped | Tests/LastTrackAppTests/AppStoreTests.swift | aRecordFromAnotherBootOrWithTheSwitchOffIsDropped | build-test |
| The watchdog releases the hold when the app's heartbeat is stale | Tests/LastTrackPowerTests/WatchdogTests.swift | aHeartbeatOlderThanTheLimitReleasesWhileTheAppIsStillThere | build-test |
| The same safety tests also pass on Xcode 27 | Tests/LastTrackPolicyTests/PolicyTests.swift | userCancelDuringCountdownDisarmsAndNeverShutsDown | build-test-xcode-27 |
| The plugin manifests and the skill they carry are well formed | scripts/check-manifests.sh | - | plugin-manifests |
| The skill's behaviour evals reach only a stub `lasttrack`, never the installed app (the runner drops it from `PATH`; see [EVALS.md](EVALS.md)) | scripts/test-evals.sh | - | build-test |
| Claude Code asks before a Bash command arms the end action or changes it (the agent guard hook, `skill/lasttrack/scripts/guard-arm.sh`) | scripts/test-guard-arm.sh | - | build-test |
