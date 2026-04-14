# nemo-for-ubuntu

Install a patched `nemo` package on Ubuntu/Pop!_OS systems where `apt install nemo` fails because of an `xapp` / `libxapp1` dependency mismatch.

This repository provides a helper script, `apt-install-fixed-nemo.sh`, that:

1. downloads the current `nemo` `.deb`
2. unpacks it
3. removes the `xapp` dependency from the package metadata
4. rebuilds a patched `.deb`
5. installs it with `dpkg`
6. runs `apt-get -f install`
7. places `nemo` on hold so a normal upgrade does not immediately replace it

## Why this exists

On some Ubuntu-based systems, especially when third-party PPAs are involved, installing Nemo can fail with an error like this:

```text
The following packages have unmet dependencies:
 xapp : Depends: libxapp1 (= 2.2.8-1) but 2.8.1+klbkjammy is to be installed
E: Unable to correct problems, you have held broken packages.
```

This usually means your system has a mixed package set, where `xapp` and `libxapp1` are coming from different sources or versions.

This script is a workaround. It patches the local `nemo` package metadata so installation can proceed without `xapp` being declared as a hard dependency.

## Important warning

This is not the cleanest fix.

The proper fix is usually to make your package sources consistent again, often by removing or purging the PPA that introduced the mismatched `libxapp1` package.

Use this script only if you intentionally want the workaround.

## Background: why not always just fix the package sources?

In many cases, the cleanest fix really is to restore package-source consistency. For example, an Ubuntu Budgie support thread documents the same `xapp` / `libxapp1` mismatch and reports that purging the `ppa:kelebek333/mint-tools` PPA restored normal `nemo` installation from the Ubuntu repositories.

However, this approach is not always painless once the system has already absorbed newer PPA-provided Mint libraries.

### Why the rollback can turn into dependency hell

The key problem is that `xapp` and `libxapp1` are often tied together with an exact version dependency. Debian package relationships allow version constraints including exact equality with `=`. When one package says it depends on another package at exactly one version, `apt` cannot partially mix those versions and still produce a valid solution.

In practical terms, once a PPA has installed a newer `libxapp1` than the distro package expects, `apt` may need to downgrade that library and potentially other related Cinnamon / Mint packages at the same time. Depending on what else is already installed, the solver can end up proposing removals, downgrades, or broken transitions that are much broader than just `nemo`.

That pattern is not hypothetical. The same exact-version mismatch appears in multiple reports on Ubuntu-based systems, including examples where `xapp` requires `libxapp1 (= 2.2.8-1)` while the installed candidate is a newer Mint-flavored build such as `2.6.1+victoria` or `2.8.1+klbkjammy`.

So while restoring repository consistency is still the proper long-term repair, there are real cases where it becomes a larger cleanup project than users want to take on immediately. This repository exists for that narrower case: you want `nemo` working now, and you accept a local packaging workaround.

### Sources

- [Ubuntu Budgie thread showing the exact mismatch and a successful `ppa-purge` fix](https://discourse.ubuntubudgie.org/t/solved-budgie-22-04-files-manager-icon-disappeared/7065)
- [Debian Policy: package relationship fields and exact-version operators](https://www.debian.org/doc/debian-policy/ch-relationships.html)
- [Example of the same `xapp` / `libxapp1` exact-version mismatch on another Ubuntu-Jammy-based system](https://github.com/collin80/SavvyCAN/issues/785)
- [Another report showing `xapp` blocked by a newer `libxapp1` on a Jammy-based Mint system](https://github.com/sourcegraph/app/issues/91)


## Files

- `apt-install-fixed-nemo.sh` — downloads, patches, rebuilds, installs, and holds the `nemo` package

## Requirements

You need:

- Ubuntu, Pop!_OS, or a compatible Debian-based system
- `apt`
- `dpkg-deb`
- `python3`
- `sudo`

The script uses standard tools already present on most systems.

## Usage

Clone the repository or download the script, then run:

```bash
chmod +x apt-install-fixed-nemo.sh
./apt-install-fixed-nemo.sh
```

The script will prompt for `sudo` when it reaches the install steps.

## What the script changes

The script edits the `Depends:` field inside the downloaded `nemo` package and removes `xapp`.

It then rebuilds the package as a local variant with a filename like:

```text
nemo_<version>+localfix_<arch>.deb
```

After installation, it checks whether `nemo` is held. If not, it runs:

```bash
sudo apt-mark hold nemo
```

This helps prevent `apt upgrade` from immediately replacing your patched package with the repository version.

## Optional environment variables

You can customize the working directory and cleanup behavior:

```bash
WORKDIR=/path/to/workdir ./apt-install-fixed-nemo.sh
KEEP_WORK=1 ./apt-install-fixed-nemo.sh
```

### Variables

- `WORKDIR` — directory used to download and rebuild the package
- `KEEP_WORK=1` — keep extracted files after the script exits

## Example

```bash
git clone https://github.com/yourname/nemo-for-ubuntu.git
cd nemo-for-ubuntu
chmod +x apt-install-fixed-nemo.sh
./apt-install-fixed-nemo.sh
```

## Verifying the result

Check the installed version:

```bash
apt-cache policy nemo
```

Check whether the package is held:

```bash
apt-mark showhold
```

You should see `nemo` listed if the hold was applied.

## Undoing the hold

If you later want to allow upgrades again:

```bash
sudo apt-mark unhold nemo
```

## Limitations

- This only patches the top-level `nemo` package metadata.
- It does not repair the underlying repository mismatch on your system.
- A future distro or package change may make the workaround stop working.
- If Nemo actually requires a component provided by `xapp` on your system, runtime issues are possible.

## Recommended clean fix

If your problem was caused by a PPA, consider restoring package consistency instead of using this workaround. For example:

```bash
sudo apt install ppa-purge
sudo ppa-purge ppa:kelebek333/mint-tools
sudo apt update
sudo apt install nemo
```

That approach is preferable when possible because it restores matching versions of `xapp`, `libxapp1`, and related packages.

## License

MIT
