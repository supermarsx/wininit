# Contributing to WinInit

Describe the deployment problem first: Windows edition/build, PowerShell version, profile, and whether it happens on a clean run or resume. Discuss changes to defaults before implementing them.

Keep changes focused. Exercise provisioning changes in a disposable Windows VM with a snapshot, never on a workstation holding your only copy of data. Mock registry, service, network and package operations in automated tests. Cover partial failure, re-run, preview, and rollback as applicable; identify anything that was not tested. Do not submit real host inventories, credentials or private logs.
