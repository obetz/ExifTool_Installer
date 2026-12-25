# ExifTool Installer for Windows

The code in this repository builds and publishes Windows packages of [ExifTool](https://exiftool.org/) by Phil Harvey:

- a **ZIP package** (portable: unpack and run `ExifTool.exe`) and
- an **Inno Setup installer** (per-user or all-users, optional PATH entry, uninstaller)

for both **32-bit** and **64-bit** Windows. The build is automated by one script, which runs the upstream selftest and publishes the results as a GitHub release.

This repository contains only the build tooling. ExifTool itself is not modified, and the packages are not affiliated with Phil Harvey's distribution. The stripped-down Perl environment required to run ExifTool must be built separately. Information on this is available in https://oliverbetz.de/pages/Artikel/Portable-Perl-Applications and https://oliverbetz.de/pages/Artikel/ExifTool-for-Windows and the ExifTool forum.

## What's in a release

Each release contains:

| File              | Content                                         |
| ----------------- | ----------------------------------------------- |
| ExifTool_install_ | installer, 32-bit package (runs on any Windows) |
| ExifTool_install_ | installer, 64-bit package (64-bit Windows)      |
| exiftool-         | portable 32-bit package                         |
| exiftool-         | portable 64-bit package                         |

GitHub also attaches automatic "Source code" archives to each release. They contain only the README and license files; the build scripts are not part of them.

The package is ExifTool, a bundled Strawberry Perl runtime and a small launcher. Licenses are in `readme_windows.txt`, which is shipped inside each package.

## Building

Requirements (Windows):

- PowerShell 5.1 (included in Windows 10 and 11)
- [7-Zip](https://www.7-zip.org/) in `C:\Program Files\7-Zip`
- [Inno Setup 7](https://jrsoftware.org/isinfo.php) in `C:\Program Files\Inno Setup 7`
- Internet access to `api.github.com` and `github.com` (the script downloads the latest ExifTool release)

The script will:

1. find the latest ExifTool version on https://github.com/exiftool/exiftool/tags and skip it if its release already exists,
2. merge it with the pre-built Perl environment (excluding a few files only in Phil's GitHub package)
3. run ExifTool's selftest, and stop if any test fails (check log in `work\`),
4. build the ZIPs and installers with Inno Setup
5. upload them as a new **draft** release, with the notes for this version taken from the 'Changes' file in the upstream ExifTool download

Remarks
* the upload requires a GitHub fine-grained personal access token in the EXIFTOOL_RELEASE_TOKEN environment variable
* The draft is visible only to the repository owner, needs review and publish action

The build folders:

- `work\` holds temporary files and can be deleted at any time.
- `dist\` holds the deliverables, including `exiftool_latest_version.txt`. That file is meant for the project website and is not uploaded to the release.

## Files

| File                              | Purpose                                                                |
| --------------------------------- | ---------------------------------------------------------------------- |
| build.cmd                         | entry point: runs the build script with the right settings             |
| build_release.ps1                 | downloads, assembles, tests, packages and publishes both architectures |
| ExifTool.iss                      | Inno Setup script for both architectures (/DVersion= and /DArch=)      |
| ExifTool32.exe, ExifTool64.exe    | launcher executables that start the bundled Perl                       |
| perl-5.32.1.1_xx_for_ExifTool.zip | Strawberry Perl 32 and 64 bit stripped  runtimes                       |
| Perl-5.32.1.1_selftest_files.zip  | Perl files required to run ExifTool's selftests                        |
| readme_windows.txt                | readme shipped inside each package                                     |

## Licenses

- ExifTool: see [exiftool.org](https://exiftool.org/).
- Strawberry Perl: see the license archive in the Perl ZIP and [strawberryperl.com](https://strawberryperl.com/).
- Launcher and build scripts: see `readme_windows.txt`.

## Author

Launcher, build scripts and installer: Oliver Betz, [oliverbetz.de](https://oliverbetz.de/pages/Artikel/ExifTool-for-Windows).
