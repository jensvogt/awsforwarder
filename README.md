# awsforwarder

A Qt 6 desktop application that sets up and supervises `kubectl` port forwards into AWS EKS
clusters, so local tools (SQL clients, OpenSearch dashboards, …) can talk to services that only
exist inside a cluster.

It takes care of the whole chain: single sign-on via OneLogin, temporary AWS credentials via STS,
refreshing the kubeconfig, creating the forwarder pod, starting the port forwards and fetching the
matching database credentials from AWS Secrets Manager.

## What it does

On refresh (per environment tab, or via the refresh button) the application:

1. **Authenticates against OneLogin** — fetches an OAuth2 token with the configured
   `clientId`/`clientSecret`, requests a SAML assertion for the environment's app id, and answers
   the MFA challenge with a TOTP token generated from the configured OTP key.
2. **Assumes an AWS role** — calls STS `AssumeRoleWithSAML` with the role/principal ARN extracted
   from the SAML assertion and writes the resulting temporary credentials into the AWS credentials
   file under the `int` / `prod` profile.
3. **Updates the kubeconfig** — calls EKS `DescribeCluster` and patches the cluster's `server`
   endpoint and `certificate-authority-data` in the configured kubeconfig file.
4. **Starts the forwarder pod** — if the pod `<namespace><suffix>` does not exist, it is created
   from the configured forwarder image (default `ghcr.io/david-lor/portforward:latest`) with one
   `PORT_<remotePort>` environment variable per configured service, then waited on until ready.
5. **Starts the port forwards** — runs `kubectl port-forward pod/<namespace><suffix>` with all
   configured `localPort:remotePort` pairs as a background process. Processes are killed when the
   application exits.
6. **Resolves secrets** — reads each service's secret from AWS Secrets Manager, stores
   username/password in the configuration file and writes the passwords into the SQL Workbench
   settings file, so connections there work without manual copy/paste.

The main window has one tab per environment (`pim-dev`, `pim-int`, `pim-prod`), each listing the
configured services with cluster, local port, remote port, last start and session expiry. `F5`
reloads a table, double-click (or *Edit Service* from the context menu) opens the service details,
and *Start SQL Workbench* in the context menu launches SQL Workbench for the selected service. A
log pane at the bottom shows the application log.

## Requirements

| Dependency | Version used in CI | Notes |
|---|---|---|
| CMake | ≥ 3.28 | enforced by `CMakeLists.txt` |
| C++ compiler | MSVC 2022 / AppleClang / GCC | C++20, no compiler extensions |
| Qt | 6.10.1 | modules `Core`, `Gui`, `Widgets`, `Network`, `Xml` |
| AWS SDK for C++ | vcpkg | components `core`, `secretsmanager`, `sts`, `eks` |
| yaml-cpp | vcpkg | kubeconfig editing |

At runtime the `aws` CLI and `kubectl` must be installed; their paths are taken from the
configuration file (`aws.exec` and `kubernetes.exec`).

## Build

The AWS SDK and yaml-cpp are consumed through [vcpkg](https://vcpkg.io); Qt is expected as a
prebuilt installation (e.g. the online installer or [aqtinstall](https://github.com/miurahr/aqtinstall)).

### Common setup

```bash
git clone https://github.com/jensvogt/awsforwarder.git
cd awsforwarder

# Skip if you already have a vcpkg checkout — just point VCPKG_ROOT at it.
git clone https://github.com/microsoft/vcpkg.git ~/vcpkg
~/vcpkg/bootstrap-vcpkg.sh                # bootstrap-vcpkg.bat on Windows
export VCPKG_ROOT=~/vcpkg
```

Install the native dependencies for your triplet (`x64-linux`, `arm64-osx`, `x64-windows`):

```bash
"$VCPKG_ROOT/vcpkg" install "aws-sdk-cpp[core,secretsmanager,sts,eks]:x64-linux"
"$VCPKG_ROOT/vcpkg" install yaml-cpp:x64-linux
```

The configure commands below pass `$VCPKG_ROOT` to CMake, so check that it is actually exported in
the shell you are using (`echo $VCPKG_ROOT`) — if it is empty, the toolchain path silently collapses
to a non-existent file and the build fails later with a confusing error (see
[Troubleshooting](#troubleshooting)). Alternatively pass the absolute path to `vcpkg.cmake`.

### Linux

System packages (Debian/Ubuntu):

```bash
sudo apt update
sudo apt install -y build-essential cmake ninja-build libcurl4-openssl-dev \
  libfreetype6-dev libfontconfig1-dev libglib2.0-dev libx11-dev libxext-dev libxrender-dev
```

Configure and build:

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" \
  -DVCPKG_TARGET_TRIPLET=x64-linux
cmake --build build --parallel "$(nproc)"
```

If Qt is not in the default search path, add `-DCMAKE_PREFIX_PATH=/path/to/Qt/6.10.1/gcc_64`.
The binary ends up at `build/awsforwarder`.

### macOS

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release \
  -DQt6_DIR="$HOME/Qt/6.10.1/macos/lib/cmake/Qt6" \
  -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" \
  -DVCPKG_TARGET_TRIPLET=arm64-osx
cmake --build build --config Release --parallel "$(sysctl -n hw.logicalcpu)"
```

This produces the app bundle `build/awsforwarder.app`. To make it redistributable, run
`macdeployqt build/awsforwarder.app`.

### Windows

From a *Developer Command Prompt for VS 2022* (x64):

```bat
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release ^
  -DCMAKE_PREFIX_PATH=C:\Qt\6.10.1\msvc2022_64 ^
  -DCMAKE_TOOLCHAIN_FILE=%VCPKG_ROOT%\scripts\buildsystems\vcpkg.cmake
cmake --build build --parallel
```

Then collect the Qt runtime next to the executable with
`windeployqt6 build\awsforwarder.exe`.

### Note on the configure step

Configuring is not read-only: `cmake` reads `version.txt` and regenerates `include/Version.h`,
and patches the `<Version>`/`<ReleaseDate>` fields in `installer/config/config.xml` and
`installer/packages/de.jensvogt.awsforwarder/meta/package.xml`. Those files will therefore show up
as modified in `git status` after a build.

## Troubleshooting

### `Could not find a package configuration file provided by "AWSSDK"`

```
CMake Error at CMakeLists.txt:34 (find_package):
  Could not find a package configuration file provided by "AWSSDK" with any
  of the following names:

    AWSSDKConfig.cmake
    awssdk-config.cmake
```

This means the vcpkg toolchain file was never executed for that build directory, so the vcpkg
install tree was never added to `CMAKE_PREFIX_PATH`. The usual cause is a build directory whose
*first* configure ran without a valid toolchain file — for example because `$VCPKG_ROOT` was not
exported, leaving `-DCMAKE_TOOLCHAIN_FILE=/scripts/buildsystems/vcpkg.cmake`.

**A toolchain file cannot be added to an existing build directory.** CMake only reads
`CMAKE_TOOLCHAIN_FILE` while it detects the system and compiler, which happens once and is then
cached; re-running `cmake` with a corrected `-DCMAKE_TOOLCHAIN_FILE` updates the cache entry but
never includes the file, so the error persists no matter what you pass. Delete the build directory
and configure again:

```bash
rm -rf build
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" \
  -DVCPKG_TARGET_TRIPLET=x64-linux
```

A successful configure logs the SDK it picked up, which is a quick way to confirm the toolchain was
applied:

```
-- Found AWS SDK for C++, Version: 1.11.880, Install Root:/path/to/vcpkg/installed/x64-linux
```

### `Could NOT find WrapVulkanHeaders (missing: Vulkan_INCLUDE_DIR)`

Harmless. Qt probes for Vulkan headers but the application does not use them; this is a status
message, not an error.

## Configuration

The application is driven by a single JSON file. The default location is

* Windows: `C:\Program Files\awsforwarder\awsforwarder.json`
* Linux/macOS: `/usr/local/awsforwarder/etc/awsforwarder.json`

and can be overridden on the command line:

```bash
awsforwarder --config /path/to/awsforwarder.json   # also: -c, --help, --version
```

Templates for all three platforms live in `dist/etc/` (`awsforwarder_linux.json`,
`awsforwarder_macos.json`, `awsforwarder_win32.json`). The packages install the platform template
under its own name, so for a local run either pass it with `-c` or copy it to the default path.
On macOS the app seeds the default path from the bundled template on first start and never
overwrites an existing file.

Shape of the file (see `dist/etc/awsforwarder_linux.json` for a filled-in template):

| Section | Purpose |
|---|---|
| `aws` | region, path to the `aws` CLI, credentials file, account ids, session/secret/validation periods (seconds) |
| `onelogin` | subdomain, user, password, `clientId`/`clientSecret`, per-environment `app-id` |
| `otp.key` | TOTP seed used to answer the OneLogin MFA challenge |
| `kubernetes` | kubeconfig path, `kubectl` path, forwarder pod name suffix, forwarder image, `clusters[]` (name, AWS account, cluster ARN) and `forwarders[]` (service, namespace, type, local/remote/cluster port, secret, workbench name) |
| `style`, `style-type` | Qt style (e.g. `Fusion`) and `light` / `dark` stylesheet |
| `workbench-configuration` | SQL Workbench settings file that receives the resolved passwords |

The file holds credentials and resolved secrets in plain text — keep its permissions tight and
keep it out of version control.

## Packaging and releases

Releases are fully automated by `.github/workflows/build-release.yml` on pushes to `main`:

* [release-please](https://github.com/googleapis/release-please) derives the version from
  conventional commits, maintains `CHANGELOG.md` / `version.txt` and tags the release.
* Per-platform jobs build and package: a Qt Installer Framework installer (Windows), a DMG
  (macOS), and `.deb` / `.rpm` packages built with `fpm` (Linux).
* All artifacts are attached to the GitHub release and published to GitHub Pages at
  <https://jensvogt.github.io/awsforwarder>, which also serves the IFW update repository used by
  the Windows installer.

Version numbers come from `version.txt` — do not edit `include/Version.h` or the installer XML
versions by hand, they are generated.

## Project layout

```
include/            headers, mirrors src/ (dto/ holds the OneLogin and Kubernetes DTOs)
src/
  main.cpp          entry point: CLI parsing, styling, AWS SDK init
  MainWindow.cpp    window frame, menu and toolbar
  MainWidget.cpp    environment tabs, service tables, log view, worker threads
  session/          SessionWorker — per-namespace orchestration of the login chain
  service/          REST clients for OneLogin and the Kubernetes API
  secrets/          SecretsWorker — Secrets Manager lookups, SQL Workbench config
  kubernetes/       KubernetesWorker — forwarder pod and port-forward lifecycle
  utils/            configuration, AWS/OneLogin/Kubernetes helpers, OTP, process handling
resources/          icons (light/dark), Qt stylesheets, .qrc
dist/etc/           configuration templates per platform
installer/          Qt Installer Framework configuration and package metadata
cmake/              version and installer-metadata helpers
.github/workflows/  release, build and packaging pipeline
```
