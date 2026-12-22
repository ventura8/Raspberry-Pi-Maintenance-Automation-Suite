# Dependency refresh — December 21, 2026

The v1.2.0 refresh audits the suite's Docker and GitHub Actions dependencies against their official release metadata and the supported distributions' package repositories. Distribution lanes remain Debian trixie, Ubuntu 26.04, Fedora 46, Rocky 10 and rolling Arch.

## Updated pins

| Dependency             | Previous                 | Updated                  | Evidence                                                                                                 |
| ---------------------- | ------------------------ | ------------------------ | -------------------------------------------------------------------------------------------------------- |
| Arch base image        | `base-20261206.0.635019` | `base-20261213.0.638843` | [Official image tags](https://hub.docker.com/_/archlinux/tags), Dependabot #41                           |
| SonarQube scan action  | `v8.5.1`                 | `v9.0.0`                 | [Release](https://github.com/SonarSource/sonarqube-scan-action/releases/tag/v9.0.0), Dependabot #43      |
| GitHub release action  | `v3.0.5`                 | `v3.1.0`                 | [Release](https://github.com/softprops/action-gh-release/releases/tag/v3.1.0); supersedes #42's `v3.0.6` |
| hadolint               | `v2.16.1`                | `v2.17.0`                | [Release and publisher checksums](https://github.com/hadolint/hadolint/releases/tag/v2.17.0)             |
| lizard                 | `1.26.1`                 | `1.26.2`                 | [PyPI](https://pypi.org/project/lizard/1.26.2/)                                                          |
| kcov source fallback   | `v43`                    | `v44`                    | [Release](https://github.com/SimonKagstrom/kcov/releases/tag/v44)                                        |
| Fedora curl            | `8.23.0`                 | `8.24.0`                 | Fedora 46 `dnf repoquery --latest-limit=1`                                                               |
| Fedora ca-certificates | `2026.2.92_v9.0.319`     | `2026.2.94_v10.0.405`    | Fedora 46 `dnf repoquery --latest-limit=1`                                                               |

Actions remain pinned to the release commit SHA. The hadolint binary uses the publisher's SHA-256 checksum through Docker `ADD --checksum`.

kcov 44 emits the Cobertura `branches-valid` attribute itself. Coverage normalization now uses the XML parser to add a default only when absent, preserving newer reports and avoiding duplicate attributes from the previous text patch.

SonarQube v9 changes Windows archive extraction; this suite's Linux scan job needs no migration. The release action retains its Node 24 runtime and existing input defaults, while adding stricter asset verification. This suite publishes release notes without custom binary assets.

## Verified current

The official GitHub latest-release endpoints confirmed checkout `v7.0.1`, upload-artifact `v7.0.2`, download-artifact `v8.0.2`, setup-buildx-action `v4.4.1` and actionlint `v1.7.12`. PyPI confirmed mdformat and mdformat-gfm `1.0.0`.

Disposable official Debian trixie and Ubuntu 26.04 containers refreshed apt metadata and compared each pinned package against its candidate version. Every existing upstream-version wildcard matched the current candidate, including security revisions. Rocky 10 plus EPEL repository queries matched all existing package pins. Fedora repository queries identified the two changes above; remaining pins matched. Arch continues to run `pacman -Syu`, so its dated base does not freeze rolling package updates.

## Validation

Run `./scripts/build-and-test.sh --full` before release to exercise the refreshed lint tools, kcov fallback and each distribution's real install/update/uninstall flow. Metadata checks establish available versions; the Docker gates establish installation and suite compatibility. Keep all existing coverage and complexity thresholds, without suppressions.
