# Security policy

## Reporting a vulnerability

Please report security problems **privately**, through GitHub's private vulnerability reporting:

1. Open the repository's **Security** tab.
2. Choose **Report a vulnerability** (or go straight to [the form](https://github.com/dutchakdev/lidarka/security/advisories/new)).
3. Describe the problem, how to reproduce it, and its impact. Include the device, the iOS version and the build number (Settings › About in the app) when they matter.

Do not open a public issue, pull request or discussion for a vulnerability. Only the maintainers see the report.

We aim to acknowledge a report within a week, keep you posted while we fix it, and credit you in the advisory unless you prefer otherwise. Lidarka is a volunteer project without a bug bounty.

## Supported versions

Only the latest release on the App Store (and the latest TestFlight build) gets security fixes.

## Scope

In scope: the Lidarka app and the code in this repository, for example the parsers for imported files (USDZ, OBJ, STL, PLY, GLB, 3MF, ZIP) and, once it ships, pairing and transfer with the Mac companion.

Out of scope: problems in iOS or Apple frameworks (report them to [Apple](https://security.apple.com)), and the developer build scripts in `scripts/` when run on machines you control.

Lidarka has no servers and no accounts, and collects no data, so there is no user data held by us to leak.
