# Contributing to Skippy Beta

This repository maintains the 21 tools that shipped in the 1.0.0 beta. Improvements to reliability, accessibility, documentation and the existing tools are welcome. Discuss larger changes in an issue first.

1. Fork the repository and branch from `main`.
2. Follow the [build guide](docs/Building.md). Keep source changes focused and include a test that exercises the behaviour you changed.
3. Run `Scripts/test.sh` and `Scripts/build-macos.sh`. For interface changes, check light and dark appearance, keyboard navigation, reduced motion and smaller displays.
4. Describe the problem, expected result, tests run and anything still unverified. Use dummy data in screenshots and remove personal information from logs.
5. Open a pull request. Update the documentation if behaviour, permissions or shortcuts changed.

Keep generated app bundles, local settings, signing materials, service credentials and customer data out of commits. Contributions use [MPL-2.0](LICENSE). Include notices for third-party work and only submit material you can share under the project terms.

For sensitive reports, follow the [security policy](SECURITY.md).
