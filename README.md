# dotfiles-linux

Bash dotfiles for Linux, managed by the separate [homeskillet](https://github.com/nicholashoule/homeskillet) CLI. This
repository holds the configuration, its setup steps, and shell checks; the manager's Go source, tests, and releases live
in the homeskillet repository.

## What's Included

- **Shell:** `.bashrc`, `.bash_profile`, and `.bash_logout`, with one snippet per tool in `~/.bashrc.d` for AWS, Google
  Cloud, Go, .NET, kubectl, OpenTofu, Terraform, and Python with uv, plus history, aliases, functions, and fzf's search
  keys. Telemetry is off wherever a tool allows it.
- **Completion:** Tab completion through bash-completion on any distribution, completions for the snippets' tools and
  for homeskillet, and a directory for your own, loaded on first use. Completion lists color directories, files, and
  subcommands apart (`.inputrc`).
- **Prompt:** Oh My Posh with the `bubblesextra` theme, showing the path, Git state, language versions, battery, and the
  date and time.
- **Terminal:** Ptyxis and GNOME Terminal set to the prompt's Nerd Font, with Ctrl+C and Ctrl+V for copy and paste, as
  in VS Code's terminal.
- **Tools:** Git defaults, tmux, vim, and curl settings, and `.hushlogin`.
- **Helpers and setup steps:** a starter `~/.gitconfig` for your identity, commit signing, and GitHub and GitLab
  credentials, a commented `local.sh` for this machine's overrides, and reviewed installers for Oh My Posh, its font,
  general command-line packages, the .NET SDK, VS Code and its extensions, Go, and uv.
- **Safety:** a pre-commit hook, CI, and `.gitignore` rules that keep secrets and personal details out of this public
  repository, plus regression checks.

## Install

Install [homeskillet](https://github.com/nicholashoule/homeskillet) v0.3.0 or later, which the commands below need.
Every release publishes a static binary per platform and a `SHA256SUMS` file on its
[Releases](https://github.com/nicholashoule/homeskillet/releases) page. Download the Linux binary for your machine
(`homeskillet-linux-arm64` on Arm), check it, and let it install itself:

```sh
gh release download --repo nicholashoule/homeskillet --pattern homeskillet-linux-amd64 --pattern SHA256SUMS
grep ' homeskillet-linux-amd64$' SHA256SUMS | sha256sum --check
chmod +x homeskillet-linux-amd64
./homeskillet-linux-amd64 self install
rm homeskillet-linux-amd64 SHA256SUMS
```

Without the GitHub CLI, download the same two files from the Releases page. `gh attestation verify
homeskillet-linux-amd64 --repo nicholashoule/homeskillet`, run before `self install`, also confirms that the release
workflow built the binary from its tag. With Go installed, `make install` in a checkout of the homeskillet repository
builds and installs it instead; Go is needed only to build the manager, not to use this configuration.

`self install` keeps each version under `~/.local/share/homeskillet/versions/` and links `~/.local/bin/homeskillet` to
the active one; this repository's `.bashrc` already puts `~/.local/bin` on PATH. From then on, homeskillet updates
itself, downloading only from its own GitHub releases and checking each download against the release's `SHA256SUMS`, and
keeps the version you had so going back is one command:

```sh
homeskillet version           # version and build details
homeskillet update            # install the newest release, if it is not installed
homeskillet update --dry-run  # download and check it, but change nothing
homeskillet self releases     # the published releases, and which are installed
homeskillet use previous      # roll back; update's closing note names the version
```

Keep this clone in a permanent location, because installed symlinks point into it. From the repository root:

```sh
git config core.hooksPath .githooks
homeskillet status --repo .
homeskillet link --repo . --dry-run
homeskillet link --repo .
homeskillet setup --repo .
```

The first command turns on the pre-commit hook that blocks secrets (see [Secrets](#secrets)); Git needs it once per
clone.

`status` is the default command and never changes files. It reports each file as `missing`, `linked`, `conflict`, or
`no-source` (the file is absent from this repository). Conflicts and missing sources make both `status` and `link` exit
nonzero, so `status` doubles as a check that `link` would succeed. Options follow the command; from another directory,
pass `--repo` with the path to this clone. Run `homeskillet -h` for every command and option.

Linked files run with your privileges, so `link` refuses a clone that someone else could modify, much like OpenSSH's
StrictModes. The clone and every linked file must be owned by you and not writable by your group or others, and each
directory above the clone must be owned by you or root and not writable by others unless it is sticky, like `/tmp`. The
manager also refuses to run as root unless given `--allow-root`, and refuses system directories such as `/`, `/home`,
`/usr`, and `/etc` as the home, repository, or install prefix.

Existing files, directories, and unrelated symlinks are never overwritten. Before installing, inspect each conflict and
move the original into a backup directory. For example, for an existing `.bashrc`:

```sh
mkdir -p "$HOME/.local/state/dotfiles-backups"
backup=$(mktemp -d "$HOME/.local/state/dotfiles-backups/backup.XXXXXX")
mv -i "$HOME/.bashrc" "$backup/"
```

Repeat for the other conflicts you choose to replace, then run `link` again. No automatic backup or force-overwrite mode
is provided. Existing shells do not reload automatically; open a new terminal after installation.

## Update and Uninstall

To update, run `git pull` in this clone, then `homeskillet link --repo .` to link any new files. Changes to files that
are already linked take effect at once, in new shells; there is nothing to reinstall. `homeskillet update` updates
homeskillet itself (see [Install](#install)).

`reload` applies the changes in the shell you are in. It replaces the shell with a new one of the same kind, login or
not, after saving its history, and refuses while the shell has jobs. Exported variables carry over, so one the dotfiles
no longer set, or whose default they change, keeps its old value until you open a new terminal. Leave a Python virtual
environment first, since its `deactivate` command does not carry over. In VS Code's terminal, its shell integration,
such as the marks beside commands, is off after `reload` until you open a new one, since VS Code loads it only as it
starts the shell.

To uninstall, unlink, then restore anything you backed up:

```sh
homeskillet unlink --repo . --dry-run
homeskillet unlink --repo .
```

`unlink` removes only the links that point into this clone. Settings that tools saved outside it stay until you remove
them: Go's telemetry choice, Oh My Posh's auto-reload setting, `~/.vim/undo`, and anything the setup steps installed,
such as `~/.dotnet` or the font in `~/.local/share/fonts`.

## Setup Steps

`homeskillet setup` offers the steps declared in [dotfiles.json](dotfiles.json). Each one is shown exactly as it will
run, from the repository root with `HOME` set, and runs only if you answer yes; a step is skipped once the file it
`creates` exists or the command it `provides` is on PATH or in `~/.local/bin`. Steps run with `~/.local/bin` added to
the end of PATH, so a step can use a program that an earlier step installed there, as `meslo-nerd-font` does with
`oh-my-posh`. `homeskillet setup --repo . --dry-run` lists them without running anything.

| Step | Runs | Done when |
| --- | --- | --- |
| `gitconfig` | [init-gitconfig.sh](home/.local/share/helpers/sh/init-gitconfig.sh): a starter `~/.gitconfig` with commented examples, plus commit signing and the `gh` and `glab` credential helpers when the machine is ready for them | `~/.gitconfig` exists |
| `local` | [init-local.sh](home/.local/share/helpers/sh/init-local.sh): a starter `~/.bashrc.d/local.sh` for this machine's own settings, holding only commented examples | `~/.bashrc.d/local.sh` exists |
| `packages` | [install-packages.sh](home/.local/share/helpers/sh/install-packages.sh): the missing packages from [packages.txt](home/.config/dotfiles/packages.txt), such as `fzf`, `jq`, and `ripgrep`, with dnf or apt (needs sudo); the list says what each is for | it has succeeded with the list and helper as they are |
| `oh-my-posh` | [install-oh-my-posh.sh](home/.local/share/helpers/sh/install-oh-my-posh.sh): the latest release's binary into `~/.local/bin`, checked against the release's SHA-256 checksums, then config auto-reload turned on once | `oh-my-posh` is on PATH or in `~/.local/bin` |
| `meslo-nerd-font` | [install-font.sh](home/.local/share/helpers/sh/install-font.sh): the Meslo Nerd Font from its latest release, checked against its SHA-256 | the font is in `~/.local/share/fonts` |
| `dotnet-sdk` | [install-dotnet.sh](home/.local/share/helpers/sh/install-dotnet.sh): the latest LTS SDK into `~/.dotnet` | `~/.dotnet/dotnet` exists |
| `vscode` | [install-vscode.sh](home/.local/share/helpers/sh/install-vscode.sh): VS Code from Microsoft's signed package repository with dnf or apt (needs sudo), unless it is here, then the missing standard extensions from [extensions.txt](home/.config/vscode/extensions.txt) | it has succeeded with the list and helper as they are |
| `vscode-ai` | the same helper, for AI assistants, from [extensions-ai.txt](home/.config/vscode/extensions-ai.txt); decline it to go without | it has succeeded with the list and helper as they are |
| `vscode-additional` | the same helper, for other languages and tools, from [extensions-additional.txt](home/.config/vscode/extensions-additional.txt); decline it for the standard ones alone | it has succeeded with the list and helper as they are |
| `vscode-devtools` | the same helper, to debug in Firefox and use Edge's developer tools, from [extensions-devtools.txt](home/.config/vscode/extensions-devtools.txt); VS Code debugs Chrome and Edge without it | it has succeeded with the list and helper as they are |
| `vscode-replaced` | the same helper, removing the extensions our lists replace, such as Black's and Flake8's by Ruff, from [extensions-replaced.txt](home/.config/vscode/extensions-replaced.txt); decline it to keep them | it has succeeded with the list and helper as they are |
| `vscode-settings` | [init-vscode.sh](home/.local/share/helpers/sh/init-vscode.sh): no extension recommendations, no telemetry, and Ctrl+C and Ctrl+V in VS Code's terminal | it has succeeded with the helper as it is |
| `go` | [install-go.sh](home/.local/share/helpers/sh/install-go.sh): the newest patch of the Go release one behind the latest into `~/.local/share/go`, checked against go.dev's SHA-256, with `go` and `gofmt` linked into `~/.local/bin` | `go` is on PATH |
| `uv` | [install-uv.sh](home/.local/share/helpers/sh/install-uv.sh): the latest release's `uv` and `uvx` into `~/.local/bin`, checked against the release's SHA-256, ahead of any `uv` your distribution installed | `~/.local/bin/uv` exists |

The installers download from the internet, so read each step before approving it. Nothing downloaded is piped into a
shell: `install-dotnet.sh` saves Microsoft's installer to a file and runs it only if it is a script, and
`install-oh-my-posh.sh`, `install-go.sh`, and `install-uv.sh` download the binary or archive for this CPU and install it
only if its SHA-256 matches the checksum the release publishes. Oh My Posh's own `install.sh` checks no checksum and
also fetches its themes, which needs `unzip`; these dotfiles bring their own themes. uv's own installer is a download
piped into a shell that offers to edit `.bashrc`. A download with `curl` is tried again after a timeout or a temporary
server error, and every installer stops if one still fails.

Once linked, `install-dotnet.sh` is also a command of its own. Its optional first argument picks what to install: `LTS`
or `STS`, a release such as `10.0` (or `10`), a feature band such as `10.0.1xx`, or an exact SDK version such as
`10.0.100`. Other options pass through to Microsoft's `dotnet-install.sh`, for example `--install-dir DIR`, `--runtime
aspnetcore`, or `--dry-run`:

```sh
install-dotnet.sh 9.0            # the latest .NET 9 SDK
install-dotnet.sh 10.0.100       # exactly SDK 10.0.100
install-dotnet.sh STS --dry-run  # what the latest STS release would download
```

Packages from your distribution, such as `sudo dnf install dotnet-sdk-8.0`, work as well; the snippets handle either
kind of install.

## Helpers

Helper commands live in [home/.local/share/helpers/sh/](home/.local/share/helpers/sh/) and are linked into
`~/.local/share/helpers/sh/`, which `.bashrc` adds to the end of PATH so a helper never shadows another command. The
setup steps run them from the repository; afterward they are ordinary commands:

| Helper | Does |
| --- | --- |
| [init-gitconfig.sh](home/.local/share/helpers/sh/init-gitconfig.sh) | Creates a starter `~/.gitconfig` unless one exists, even as a symlink; `--force` renames an existing one to a timestamped backup and replaces it; `--dry-run` only reports |
| [init-local.sh](home/.local/share/helpers/sh/init-local.sh) | Creates `~/.bashrc.d/local.sh`, readable only by you and holding only commented examples, unless one exists; `--force` renames an existing one to a timestamped backup and replaces it; `--dry-run` only reports |
| [install-packages.sh](home/.local/share/helpers/sh/install-packages.sh) | Installs the packages `~/.config/dotfiles/packages.txt` (or a list you name) has that are missing, with dnf or apt (needs sudo); `--dry-run` only reports |
| [install-dotnet.sh](home/.local/share/helpers/sh/install-dotnet.sh) | Installs a .NET SDK with Microsoft's `dotnet-install.sh`: the latest LTS, or the release or version you name, into `~/.dotnet` unless told otherwise |
| [install-vscode.sh](home/.local/share/helpers/sh/install-vscode.sh) | Installs VS Code from Microsoft's signed package repository with dnf or apt (needs sudo), unless it is here, then the extensions `~/.config/vscode/extensions.txt` (or a list you name) has that are missing; `--no-extensions` installs VS Code alone; `--remove` uninstalls those `extensions-replaced.txt` names; `--dry-run` only reports |
| [init-vscode.sh](home/.local/share/helpers/sh/init-vscode.sh) | Hides extension recommendations, turns telemetry off, makes Ctrl+C copy and Ctrl+V paste in the terminal, stops the Python extension from asking to relaunch it, and marks column 120, for VS Code, Insiders, VSCodium, Flatpaks, and their profiles; keeps what you set yourself and a backup; `--dry-run` only reports |
| [install-go.sh](home/.local/share/helpers/sh/install-go.sh) | Installs Go from go.dev into `~/.local/share/go` (or `GO_INSTALL_DIR`): the newest patch of the release one behind the latest, the latest with `--latest`, or a version (`install-go.sh 1.26.10`), counting only stable releases, by version number, after checking the archive's SHA-256; links `go` and `gofmt` into `~/.local/bin`, which leads PATH; rerun it to move to a newer patch. A newer toolchain stays unless you name a version, versions are read with `GOTOOLCHAIN=local` so a `go.mod` cannot switch toolchains, and `--dry-run` reports what it would install |
| [install-oh-my-posh.sh](home/.local/share/helpers/sh/install-oh-my-posh.sh) | Installs Oh My Posh from its GitHub release into `~/.local/bin`, the latest or the version given (`install-oh-my-posh.sh 31.9.1`), after checking the binary's SHA-256; leaves a matching binary alone; turns on config auto-reload |
| [install-font.sh](home/.local/share/helpers/sh/install-font.sh) | Installs the Meslo Nerd Font, or the font files you name, for this user; needs no Oh My Posh; `--dry-run` only reports |
| [install-uv.sh](home/.local/share/helpers/sh/install-uv.sh) | Installs `uv` and `uvx` from uv's GitHub release into `~/.local/bin`, which leads PATH, the latest or the version given (`install-uv.sh 0.13.6`), after checking the archive's SHA-256 and that the unpacked `uv` reports that version; leaves a `uv` already at that version alone; rerun it to move to a newer release |

## Layout

```text
home/                        linked into your home directory, file by file
  .bashrc  .bash_profile     shell startup
  .bash_logout               login shell logout
  .bashrc.d/                 one snippet per tool, plus aliases and functions
  .config/git/  .config/tmux/  .config/ruff/  .config/oh-my-posh/themes/
  .config/dotfiles/packages.txt  .config/vscode/extensions*
                             what the install helpers install
  .local/share/helpers/sh/   helper commands
  .curlrc  .hushlogin  .inputrc  .vimrc
dotfiles.json                platform and setup steps for homeskillet
scripts/check-secrets.sh     secret scan, run by the hook and CI
tests/check.sh               regression checks
.githooks/pre-commit         pre-commit hook
.github/                     CI and Dependabot
.pre-commit-config.yaml      optional pre-commit checks
AGENTS.md  CODEOWNERS  LICENSE  .editorconfig  .gitattributes  .gitignore
```

## Manage Files

Everything meant for your home directory lives under `home/`; repository tooling ([scripts/](scripts/),
[tests/](tests/), [.githooks/](.githooks/), and CI) stays outside it and is never linked. homeskillet links every file
under `home/` to the same path in your home directory, skipping `.DS_Store` and `.git`; [dotfiles.json](dotfiles.json)
declares only the platform and the setup steps. Adding a file under `home/` is all it takes:
`home/.config/example/config.toml` becomes `~/.config/example/config.toml` on the next `link`. Files are linked one by
one, never whole directories such as `.config` or `.bashrc.d`, so other files in those directories stay yours. Target
parent directories that already exist must be real directories, not symlinks.

Once linked, editing either the home-directory path or the repository file changes the same file. Review with `git
diff`, then commit and push with Git. On another machine, pull and run `status`, preview, and `link` again. Content
updates take effect through existing links; new files need `link`. Keep credentials, tokens, private keys, and
machine-specific secrets out of Git; [Secrets](#secrets) describes what enforces that.

To stop linking a file, remove or rename it under `home/`, then run `link` again, which also removes its old link. To
remove every link, as before deleting the clone, unlink:

```sh
homeskillet unlink --repo . --dry-run
homeskillet unlink --repo .
```

`unlink` removes only links that point to files under `home/` in this clone. It does not remove source files or parent
directories, or restore your backups.

After moving the clone, run `link` from its new location, which points the links there. That needs homeskillet v0.7.0 or
later; with an earlier version, unlink before moving the clone.

Every file is checked before anything changes, so a conflict or missing source prevents every change. Operations are not
transactional: an I/O failure partway through can leave a partial installation. Resolve the error and rerun the command,
which is idempotent. Do not change files under `home/` while the manager is running.

## Secrets

This repository is public, so three layers keep secrets and personal details out of it:

1. [.gitignore](.gitignore) ignores credential, key, history, and environment files anywhere in the repository,
   including under `home/`: files named `credentials` or `credentials.*`, keys and keystores, everything in `.ssh`
   except `config` and public keys, and tool files such as `.netrc`, `.npmrc`, `.pgpass`, and kubeconfig. It also
   ignores the machine-specific files under `home/` (`local.sh`, `.inputrc.local`, `.bash_logout.local`), which belong
   only in your home directory.
2. The pre-commit hook, [.githooks/pre-commit](.githooks/pre-commit), runs
   [scripts/check-secrets.sh](scripts/check-secrets.sh) on what each commit would add. It blocks files that `.gitignore`
   ignores but were added with `git add -f`; private keys and AWS, GitHub, GitLab, Slack, Google, Stripe, npm, PyPI, and
   Anthropic tokens; and your home directory path and Git email. Findings name the file and line without printing the
   secret. The same hook runs `bash -n` and, when it is installed, ShellCheck on staged shell files (by extension, Bash
   startup file name, shebang, or `# shellcheck shell=` directive), then, when [pre-commit](https://pre-commit.com) is
   installed, the checks in `.pre-commit-config.yaml` (see [Checks](#checks)). It checks the staged content, not the
   working tree, runs every check, and blocks the commit if any of them fails.
3. GitHub Actions runs the same scan over every tracked file, so a commit made without the hook, or with `git commit
   --no-verify`, still fails.

For a deliberate, secret-free copy of an ignored file, such as an `.npmrc` with only registry settings, add an exception
like `!home/.npmrc` to `.gitignore`; its contents are still scanned. For a reviewed false positive, add a `secret-scan:
allow` comment on that line. Run `bash scripts/check-secrets.sh --all` to check every tracked file by hand. On GitHub,
also turn on secret scanning and push protection, under Secret Protection in the repository's Settings, Advanced
Security, so pushes with known token formats are rejected on the server. GitHub offers them on a personal account's
public repositories, not its private ones.

## Shell Snippets

`.bashrc` sources every file in `~/.bashrc.d` in alphabetical order, and login shells reach it through `.bash_profile`.
Environment defaults apply whether or not a tool is installed; tool commands run only when the tool is on PATH, and
aliases, functions, completions, and the prompt load only in interactive shells.

| Snippet | Always applied | Interactive shells |
| --- | --- | --- |
| [00-completion.sh](home/.bashrc.d/00-completion.sh) | — | `lazy_completion` and `complete_alias`, for the other snippets and `local.sh` (see [Completion](#completion)) |
| [aliases.sh](home/.bashrc.d/aliases.sh) | — | aliases: listings (`l`, `la`, `ll`, `l.`, `adirs`, `ldirs`, `llsd`, `llsf`, `lsd`, `lsda`, `lsdir`, `lsf`), `ls` and `grep` in color, `hist`, `sudo`, `gs` (`git status`), `gitcm` (`git commit`), `githash`, `tmuxa`, `tree`, `vi` for vim, directory shortcuts (`..` to `.....`, `cd1` to `cd9`), `ips`, `locip`, and `pubip` for `allips`, `localip`, and `publicip`, and `GET`, `POST`, and the other HTTP methods with libwww-perl's `lwp-request`, when it is installed; `gs` hides Ghostscript's command, which `command gs` still runs |
| [aws.sh](home/.bashrc.d/aws.sh) | `AWS_REGION` and `AWS_DEFAULT_REGION` follow each other when one is set; otherwise your profile's region applies | `aws` completion |
| [dotnet.sh](home/.bashrc.d/dotnet.sh) | .NET telemetry and first-run banner off; `~/.dotnet` and its global tools added to PATH when present | `dotnet` completion |
| [functions.sh](home/.bashrc.d/functions.sh) | — | shell: `cddl` (to Downloads), `cdl` (`cd`, then `ls`), `cdt` (to the Desktop), `hgrep`, `paths`, `reload`, `timer`; network: `allips`, `localip`, `publicip`, `sshfingerprint`; text: `urlencode`; terminal: `colors`, `truecolor` |
| [fzf.sh](home/.bashrc.d/fzf.sh) | — | fzf's keys: Ctrl+R, Ctrl+T, Alt+C, and `**` then Tab (see [Search with fzf](#search-with-fzf)) |
| [gcp.sh](home/.bashrc.d/gcp.sh) | gcloud surveys and usage reporting off; `~/google-cloud-sdk/bin` added to PATH when present | `gcloud` completion for that install |
| [golang.sh](home/.bashrc.d/golang.sh) | `GOBIN`, or the first `GOPATH` entry's `bin`, added to PATH; Go telemetry off | — |
| [history.sh](home/.bashrc.d/history.sh) | 100,000 commands in memory and in `~/.bash_history` (200,000 lines, with their timestamps), no duplicates, saved as each command runs; every command also goes, with its time, to an archive that `hgrep` searches | — |
| [homeskillet.sh](home/.bashrc.d/homeskillet.sh) | — | `homeskillet` completion, written by homeskillet itself (`homeskillet completion bash`), so it always matches the installed version; loaded on the first Tab |
| [kubectl.sh](home/.bashrc.d/kubectl.sh) | — | `kubectl` completion, loaded on the first Tab |
| [oh-my-posh.sh](home/.bashrc.d/oh-my-posh.sh) | — | prompt with the theme named by `OHMYPOSH_THEME` (`bubblesextra` by default): the date and time on the left with a 12-hour clock (`Sun Oct 25 03:51:28 AM UTC 2026`), and the path, Git, language versions, and battery on the right, on a line of their own when the terminal is too narrow for both |
| [opentofu.sh](home/.bashrc.d/opentofu.sh) | — | `tofu` completion |
| [python.sh](home/.bashrc.d/python.sh) | — | `uv` and `uvx` completion, loaded on the first Tab |
| [terraform.sh](home/.bashrc.d/terraform.sh) | `CHECKPOINT_DISABLE=1`, so no checkpoint calls to HashiCorp | `terraform` completion |

`.bashrc` also sets `DO_NOT_TRACK=1`, a telemetry opt-out some tools honor. Go has no environment switch for telemetry,
so `golang.sh` runs `go telemetry off` once and Go keeps that setting. VS Code's telemetry and recommendations are
settings instead, in a `settings.json` that VS Code writes itself and so is never linked; `init-vscode.sh` sets them.
OpenTofu also reads the `TF_*` variables set in `terraform.sh`.

Most snippets also list optional defaults as commented exports. Uncomment one to use it on every machine, or set it in
`~/.bashrc.d/local.sh` for this one:

```sh
export CLOUDSDK_CORE_PROJECT=${CLOUDSDK_CORE_PROJECT:-example-project}
```

Defaults use the `${VAR:-value}` form, so a value already set by CI, direnv, or another file wins and load order rarely
matters. The exception is `golang.sh`, which reads `GOBIN` and `GOPATH` as it runs: set those in `golang.sh` or with `go
env -w`, not in a file that sorts after it. Prefix a snippet's name with `00-` or `zz-` to run it first or last.

History has two layers, so no command is lost and no shell slows down. Bash reads the whole history file into every new
shell and keeps the list in memory, so the live history, which up-arrow and Ctrl+R use, stays at 100,000 commands:
measured here, a million would add about 0.3 s to each new shell and 140 MB to each open one, against 0.03 s and 17 MB.
Every command also goes, with its time, to an archive that bash never loads, `~/.local/state/bash/history` (readable
only by you), and `hgrep PATTERN` searches it, printing each match with when it ran. The first interactive shell to find
no archive starts it from `~/.bash_history`, before the smaller size trims that file, so switching loses nothing.
Commands that history skips, those typed with a leading space or listed in `HISTIGNORE`, are not archived either.
History settings are assigned directly, because Bash and `/etc/profile` set them before any snippet runs; override the
sizes or filters in a later file such as `local.sh`. To move the archive, set `HISTARCHIVE` in a file that sorts before
`history.sh`, such as `00-local.sh`.

Installers that offer to edit `.bashrc`, such as gcloud's `install.sh` and uv's own installer, would write through the
link into this repository. Decline, or use `install-uv.sh`, or set `UV_NO_MODIFY_PATH=1` for uv's installer; the
snippets already handle PATH and completion. Credentials, kubeconfig files, and settings written by `aws configure` or
`gcloud config set` stay in their usual home-directory locations, unmanaged.

## Search with fzf

[fzf](https://github.com/junegunn/fzf) narrows a list as you type. Its packages leave its keys off, so `fzf.sh` turns
them on when fzf is installed, as the `packages` setup step does:

| Key | What it does |
| --- | --- |
| Ctrl+R | searches the history, starting with what you have typed; Enter puts the command on the command line, to edit or run |
| Ctrl+T | inserts files or directories at the cursor; Tab marks several |
| Alt+C | changes to a directory below this one |
| `**` then Tab | completes from a list: files after `vim **`, directories after `cd **`, processes after `kill **`, and hosts after `ssh **` |

Esc leaves a list and changes nothing. In the Ctrl+R list, recent versions of fzf let Shift+Delete remove a command.
That rewrites `~/.bash_history` from this shell's memory, so what other open shells saved since it started goes too; the
archive keeps every command.

`fzf.sh` reads the files from Fedora's, Debian's, or Ubuntu's package. Where they are missing, as in Ubuntu's container
images, it runs `fzf --bash`, which needs fzf 0.48 or later; without either, Bash's own keys stay.

## Completion

Tab completion comes from the bash-completion package (`sudo dnf install bash-completion` or `sudo apt install
bash-completion`). Fedora's `/etc/bashrc` loads it; Debian and Ubuntu leave that to the user's `.bashrc`, so this
`.bashrc` loads it when it is not loaded yet, in interactive shells, before the snippets. Either way it loads once, and
the snippets and `local.sh` can rely on it. It loads each command's completion the first time you press Tab after that
command, so installed completions cost nothing at startup.

Completions come from:

- **Files named after a command** in `~/.local/share/bash-completion/completions` (`mytool` or `mytool.bash`), which
  take precedence over the system's. Files you add there yourself stay on that machine; files you add under
  `home/.local/share/bash-completion/completions/` in this repository are linked by homeskillet and shared.
- **The snippets**, which register their tools' completions (see the table above) when the tool is installed. One that
  the tool writes itself, such as `kubectl`'s, loads on the first Tab, unless a completion file for that command exists.
- **Your own lines** in `local.sh`, which need no file:

  ```bash
  if [[ $- == *i* ]]; then
      lazy_completion gh gh completion -s bash      # a tool that writes its own completion
      alias k=kubectl && complete_alias k           # an alias, completed as its command
      complete -A hostname sshfingerprint           # anything bash's complete can do
  fi
  ```

The first Tab lists every match, whatever its case, and Shift+Tab steps through them; change that in `~/.inputrc.local`,
such as `set show-all-if-ambiguous off`.

A completion file sets `COMPREPLY` from the words on the command line and registers itself with `complete`. For example,
to complete a `deploy` command's environments, then file names:

```bash
# ~/.local/share/bash-completion/completions/deploy.bash
# Completes deploy's first argument with an environment, then file names.
_deploy() {
    local cur=${COMP_WORDS[COMP_CWORD]}
    COMPREPLY=()
    if ((COMP_CWORD == 1)); then
        mapfile -t COMPREPLY < <(compgen -W 'dev staging prod' -- "$cur")
    fi
}
complete -o default -F _deploy deploy
```

Write completions in plain Bash, as above. bash-completion 2.12 renamed its helper functions (`_init_completion` became
`_comp_initialize`) and keeps the old names only in a compatibility file, so a completion built on either set works on
some distributions and not others. `compgen -W` expands its word list, so pass it only fixed words or values you have
checked, never raw command output. The checks require every file in the repository's completions directory to register a
completion for the command it is named after.

Completion lists are in color, set by [.inputrc](home/.inputrc), readline's configuration, and by `LS_COLORS`, which
`ls` uses too. Fedora sets it for every shell; Debian and Ubuntu leave it to the user's `.bashrc`, so when nothing set
it, `.bashrc` takes it from `dircolors`, from `~/.dircolors` when that exists:

| Candidate | Color (`LS_COLORS` entry) |
| --- | --- |
| Directories, followed by `/` | `di`, bold blue by default |
| Executables, followed by `*` | `ex`, bold green |
| Symlinks, followed by `@` | `ln`, bold cyan |
| Other files | `fi` and patterns such as `*.tar`, from the distribution |
| Words that are not files, such as `homeskillet link` or `--force` | `mi`, yellow (`00;33`) |
| The part already typed | `*.readline-colored-completion-prefix`, bold magenta (`01;35`) |

Readline uses `mi`, its "missing file" color, for every candidate that is not a file, so bash cannot color subcommands
and options differently. Many distributions set `mi` to white on red, so `.bashrc` appends the last two entries to
`LS_COLORS` after the distribution's, where they win; `ls` shows a broken symlink's target in `mi` too. Readline reads
`LS_COLORS` once, when it starts, and any `bind` command starts it, so `.bashrc` sets these before bash-completion and
the snippets. `.inputrc` first includes `/etc/inputrc`, which a `~/.inputrc` would otherwise replace, to keep the
distribution's key bindings, and last includes an unmanaged `~/.inputrc.local`. Readline 8.1 or later (bash 5.1) shows
the colors; older versions skip them and keep plain lists, without errors.

## Git, Editors, and Login

[home/.config/git/config](home/.config/git/config) holds shared Git defaults: `main` as the initial branch, rebasing
pulls, automatic upstreams on first push, pruned fetches, histogram diffs, `zdiff3` conflicts, reused conflict
resolutions, and aliases such as `git ghist` and `git unstage`. It needs Git 2.37 or later. Git reads it before
`~/.gitconfig`, which wins, so keep your name, email, signing key, and credential helpers in `~/.gitconfig`.

`~/.gitconfig` is never linked, because what it holds is personal and tools such as `gh auth setup-git` add to it. The
`gitconfig` setup step creates a starter one instead, with commented examples for identity and SSH commit signing, and
turns on what the machine is ready for when it runs: GnuPG commit signing (`commit.gpgsign` and `gpg.program`) when
`gpg` has a usable secret key, and HTTPS credentials from the GitHub CLI for github.com and gist.github.com, and from
the GitLab CLI for gitlab.com, when `gh` or `glab` is installed. Those credential sections are what `gh auth setup-git`
and `glab auth login --setup-git-credential-helper` write; anything not ready is a comment naming the command that turns
it on. It never touches an existing file unless you run `init-gitconfig.sh --force`, which first renames it to
`~/.gitconfig.bak.DATE-TIME`. Git reads `~/.config/git/config` as well, so the starter needs no include. The file must
exist: `git config --global` writes to `~/.gitconfig` only when it does, and otherwise to the linked
`~/.config/git/config`, which puts the change in this repository. Set your identity after the step runs:

```sh
git config --global user.name 'Your Name'
git config --global user.email you@example.com
```

[home/.config/tmux/tmux.conf](home/.config/tmux/tmux.conf) needs tmux 3.2 or later. It moves the prefix to `C-a`, starts
windows and panes at 1, keeps 100,000 lines of scrollback, passes true color through, binds `C-a r` to reload, and sets
the terminal's title to `tmux: session:window:name - pane title`, so the window or tab shows that tmux is running. It
uses `tmux-256color` where that terminfo entry exists and `screen-256color` elsewhere, and waits 10 ms after Esc so key
sequences arrive whole without a noticeable delay in vim.

A window's tab in the tmux status bar turns red while any of its panes runs `sudo`, `sudoedit`, `su`, `doas`, or `run0`,
and every tab is red when tmux itself runs as root. Ptyxis turns its header bar red for the same reason, but inside tmux
it sees only tmux, so the tab is the signal there. tmux knows only the name of the program in front: `sudo` keeps the
terminal for a whole session when it uses its own pty (the default since sudo 1.9.14), so `sudo -i` and `sudo su -` stay
red until they exit, while a plain `su -` hands the terminal to root's shell, which looks like any other shell. Use `su
--pty -` or `sudo -i` to keep the tab red.

[home/.vimrc](home/.vimrc) works on a stock vim without plugins. It loads Vim's `defaults.vim` first (a vimrc otherwise
skips it) and follows a project's `.editorconfig` through Vim's bundled plugin. On top of that: marker folding,
two-space indents with spaces, persistent undo in a private `~/.vim/undo`, a red ruler at column 120 (`colorcolumn`),
trailing whitespace and non-ASCII characters highlighted in every window, trailing whitespace stripped on save (except
in binary files, Markdown, and diffs), and `,` as the leader key. A project whose `.editorconfig` sets `max_line_length`
gets a second ruler just past that limit.

[home/.config/ruff/ruff.toml](home/.config/ruff/ruff.toml) sets Ruff's line length to 120 for Python files in no project
of their own, for `uv format`, `uvx ruff`, and VS Code alike; a project's own settings replace it.

[home/.curlrc](home/.curlrc) shows a single progress bar instead of curl's statistics table. curl reads it on every run,
scripts included, so keep it to display preferences; the helpers pass `--disable` so it never affects them.

[home/.hushlogin](home/.hushlogin) turns off the last-login and message-of-the-day banners that `login` and `sshd` print
at the start of a session; only its presence matters.

[home/.bash_logout](home/.bash_logout) runs when a login shell exits: a console or SSH session, or `bash -l`, but not a
desktop terminal window. On a Linux virtual console (`/dev/tty1` and up) it clears the screen as the outermost shell
logs out, so the next person at the keyboard cannot read the session; `clear_console`, where installed (Debian and
Ubuntu), also erases the scrollback. SSH sessions and terminal windows keep their screen. Then it runs
`~/.bash_logout.local`, an unmanaged file for machine-specific logout tasks, when that exists.

At each login, including the graphical one (GNOME starts its session through a login shell), `.bash_profile` configures
Ptyxis and GNOME Terminal with `gsettings`. It needs `gsettings` and a user D-Bus session, skips terminals that are not
installed, and writes only settings that differ. A change made in a terminal's preferences is restored at the next
login, so change these settings in `.bash_profile` instead:

- **Font:** the Nerd Font named by `TERMINAL_FONT` (`MesloLGL Nerd Font 10`), so the prompt's glyphs render; the
  `meslo-nerd-font` setup step installs it.
- **Copy and paste:** Ctrl+C and Ctrl+V, as in other applications, replacing Ctrl+Shift+C and Ctrl+Shift+V. In Ptyxis,
  Ctrl+C copies only while text is selected; with nothing selected it interrupts the running program as usual, so click
  once to clear a selection before interrupting. GNOME Terminal consumes its copy shortcut even with nothing selected,
  which would leave no key to interrupt a program, so it keeps Ctrl+Shift+C for copy and gets only Ctrl+V for paste.
- **What Ctrl+V gives up:** while the clipboard holds text, programs no longer receive Ctrl+V. In Vim, start a block
  selection with Ctrl+Q instead.

## Customize

Keep personal and machine-specific settings out of this repository, in places homeskillet never manages:

| To change | Where |
| --- | --- |
| Environment, aliases, functions for one machine | `~/.bashrc.d/local.sh`, created by the `local` setup step with commented examples of the supported overrides and then yours; it loads in alphabetical order with the snippets, so its assignments override defaults set before it, and `${VAR:-value}` defaults set after it yield to it |
| Git name, email, signing key, credential helpers | `~/.gitconfig`, created by the `gitconfig` setup step and then yours: `git config --global` writes there; `init-gitconfig.sh --force` backs it up and writes a fresh starter |
| Logout tasks for one machine | `~/.bash_logout.local`, created by you; `.bash_logout` runs it last |
| Prompt theme | `OHMYPOSH_THEME` in `local.sh`, which loads before `oh-my-posh.sh`: a theme's name from `~/.config/oh-my-posh/themes`, such as `bubbles`, or a path to any theme file; every bundled theme except `jandedobbeleer` starts with the date and time at the left |
| Another prompt, such as Starship | decline the `oh-my-posh` setup step, or set `OHMYPOSH_THEME=none`, and start yours in `local.sh`; with neither, the system's own prompt stays |
| Completion list colors | `LS_COLORS` entries appended in `local.sh`, such as `LS_COLORS+=':mi=00;36'` (later entries win); readline settings, such as `set colored-stats off`, in `~/.inputrc.local` |
| History sizes, archive location | `HISTSIZE` and `HISTFILESIZE` in `local.sh`; `HISTARCHIVE` in a `~/.bashrc.d` file that sorts before `history.sh`, such as `00-local.sh` |
| fzf's look, or a key it took | `export FZF_DEFAULT_OPTS=...` in `local.sh` (see `man fzf`); `bind '"\C-r": reverse-search-history'` there gives Ctrl+R back to Bash |
| Tab completion for a command | `lazy_completion` or `complete_alias` in `local.sh`, or a file named after it in `~/.local/share/bash-completion/completions` for one machine, or under `home/.local/share/bash-completion/completions/` to share it (see [Completion](#completion)) |
| Another font | `install-font.sh FILE` for one you have, or your package manager; then set `TERMINAL_FONT` in `.bash_profile`, in your fork |
| Packages and VS Code extensions | the lists in `home/.config/dotfiles/packages.txt`, and `extensions.txt` (standard), `extensions-ai.txt`, `extensions-additional.txt`, and `extensions-devtools.txt` in `home/.config/vscode/`, in your fork |
| Go's `GOBIN`, `GOPATH`, or other settings | `go env -w`, which Go saves outside this repository |

Shared settings belong in the repository files themselves: the clock format is the `time_format` of the theme's `time`
segment (a Go time layout), the terminal font (`TERMINAL_FONT`) and copy and paste shortcuts are in `.bash_profile`, and
the editors and tools read the files under `home/` described above. Edits there are shared by every machine that links
this clone, so commit them deliberately.

## Troubleshooting

- **`link` reports `conflict`:** a real file or another link is in the way. Move it to a backup directory, as shown
  under [Install](#install), and rerun `link`.
- **VS Code asks to relaunch the terminal:** hover over the warning to see which extension asks. For Python, run
  `init-vscode.sh`. Python Debugger asks when you first open a Python file after the terminal, and has no setting to
  stop it; new terminals are not affected. If you do not debug Python, disable it in the Extensions view; the Python
  extension installs it again if you remove it.
- **The prompt shows boxes or question marks:** the terminal font is not a Nerd Font. Run the `meslo-nerd-font` setup
  step, then log in again or pick `MesloLGL Nerd Font` in the terminal's preferences.
- **Ctrl+C or Ctrl+V still needs Shift:** GNOME Terminal keeps Ctrl+Shift+C for copy by design; otherwise the settings
  apply at login. Log out and back in, or run `bash -l -c exit` once; then `gsettings get org.gnome.Ptyxis.Shortcuts
  copy-clipboard` prints `'<ctrl>c'`. In VS Code's terminal, run `init-vscode.sh`.
- **Ctrl+C copies instead of interrupting:** text is selected. Click once to clear the selection, then press Ctrl+C
  again.
- **Tab completes only file names:** bash-completion is not installed or not loaded. Install it, open a new terminal,
  and check that `echo "${BASH_COMPLETION_VERSINFO[*]}"` prints a version.
- **Completion lists have no colors:** `bind -v | grep colored-stats` should print `on`; readline before 8.1 leaves it
  off. If it is on but the colors are the distribution's, something ran `bind` before `.bashrc` set `LS_COLORS`, such as
  a line in `~/.bash_profile`; move it to `~/.bashrc.d/local.sh`.
- **Home, End, or Ctrl+arrow keys stopped working:** `~/.inputrc` replaces `/etc/inputrc`, which it includes to keep
  those bindings. Check that `/etc/inputrc` exists, and add missing bindings to `~/.inputrc.local`.
- **Ctrl+R, Ctrl+T, or Alt+C does not open a list:** `bind -X` should name `__fzf_history__`. If it does not, fzf is
  not installed (run the `packages` setup step, then `reload`), or it is older than 0.48 and its package's files are
  missing. If it does, the terminal takes the key first; look in its shortcuts.
- **An old command is missing from up-arrow or Ctrl+R:** the live history keeps the newest 100,000 commands. `hgrep
  PATTERN` searches the archive, which keeps every command since it started.
- **A completion file does not load:** its name must match the command (`mytool` or `mytool.bash`), and it loads once
  per shell, so after editing it run `complete -r mytool` or open a new terminal. Check it with `bash -n` and
  `shellcheck`; older bash-completion versions hide its errors.
- **No prompt theme:** check `oh-my-posh version`, and that `OHMYPOSH_THEME` names a theme that exists in
  `~/.config/oh-my-posh/themes`.
- **A commit is blocked:** the hook prints each problem as `file:line: reason`, without the secret. Remove the secret,
  or for a reviewed false positive add a `secret-scan: allow` comment or a `!path` exception to `.gitignore`. `git
  commit --no-verify` skips the hook, but CI still runs the scan.
- **A commit is blocked by `pre-commit run`:** its output names each failed hook. A fixer (line endings, final newlines,
  trailing whitespace) has already fixed the file; review and stage the fix, then commit again. To skip one hook for a
  reviewed commit, name its id: `SKIP=check-yaml git commit`. A first commit without network access fails until
  `pre-commit install-hooks` has run.
- **A new shell starts slowly:** time it with `time bash -i -c exit`, and find the slow snippet with `bash -x -i -c exit
  2>&1 | less`. Snippets start no tool but Oh My Posh; check `local.sh` and what it loads first.
- **An edit to a linked file disappears:** an editor that still has the old version open can save it over the change.
  Reload the file from disk before saving.
- **Commits fail with `gpg failed to sign the data`:** the starter turned on signing because `gpg` had a secret key, but
  Git signs with the key for `user.email`. Point it at your key with `git config --global user.signingkey KEYID`, or
  turn signing off with `git config --global commit.gpgsign false`.
- **`git config --global` changed this repository:** `~/.gitconfig` did not exist, so Git wrote to the linked
  `~/.config/git/config`. Run the `gitconfig` setup step (or `init-gitconfig.sh`), move the new lines into
  `~/.gitconfig`, and restore the repository file with `git restore home/.config/git/config`.
- **`homeskillet link` reports a conflict for `.bash_logout`:** your distribution created a default one. It is usually
  empty apart from comments; check it, then link with `--force`, which moves it to a backup.
- **Colors look wrong in tmux:** `tmux show -gv default-terminal` should print `tmux-256color`; if it prints
  `screen-256color`, this system lacks that terminfo entry, which the fallback handles.

## Requirements

Bash, a GNU/Linux userland, and homeskillet v0.3.0 or later, which added `homeskillet update`. Tools (Go, .NET, the
cloud and infrastructure CLIs, uv, Oh My Posh, tmux, vim, VS Code) and terminal applications are optional and installed
separately or through the setup steps; anything missing is skipped.

## Checks

```sh
bash tests/check.sh                        # startup files, snippets, helpers, hook, secret scan
bash tests/check.sh /path/to/homeskillet   # also link, status, unlink, and setup --dry-run
shellcheck home/.bashrc home/.bash_profile home/.bash_logout home/.bashrc.d/*.sh home/.local/share/helpers/sh/*.sh scripts/*.sh tests/check.sh .githooks/pre-commit
```

`tests/check.sh` runs everything in an empty environment and temporary homes, with stand-ins for downloads, package
managers, and VS Code, so it installs nothing and never reads or changes your real home or Git config. A check whose
tool is missing, such as vim, tmux, or Oh My Posh, is reported as skipped. It stops at the first failure and exits 0
when every check passes, 1 when one fails, and 2 on a usage error.

GitHub Actions runs the checks and ShellCheck on every push and pull request, with fzf installed, so its keys are
checked too, and with the homeskillet release `HOMESKILLET_VERSION` in [checks.yml](.github/workflows/checks.yml) names;
raise it when homeskillet releases a new version.

[.pre-commit-config.yaml](.pre-commit-config.yaml) adds optional checks for [pre-commit](https://pre-commit.com), such
as YAML and JSON syntax, whitespace, executable bits, private keys, and emoji
([demojify](https://github.com/nicholashoule/demojify-sanitize)). When pre-commit is installed, the hook runs them on
staged files after its own checks; `pre-commit install` refuses to run, because `core.hooksPath` is set, and is not
needed:

```sh
pre-commit install-hooks    # once per clone, so commits never wait on the network
pre-commit run --all-files  # every check on every tracked file (SKIP=shellcheck without Docker)
pre-commit autoupdate       # refresh the pinned hook versions
```

For a manual sandbox, point the manager at an empty directory:

```sh
test_home=$(mktemp -d)
homeskillet link --repo . --home "$test_home"
homeskillet status --repo . --home "$test_home"
homeskillet unlink --repo . --home "$test_home"
```

## Contributing

[AGENTS.md](AGENTS.md) lists the conventions for changes: scope, snippet and script structure, documentation, and the
checks to run before finishing. [.editorconfig](.editorconfig) sets matching indentation and line endings in editors
that support it. [CODEOWNERS](CODEOWNERS) requests the owner's review on pull requests.

## License and Credits

Released under the [MIT License](LICENSE). The prompt themes in
[home/.config/oh-my-posh/themes/](home/.config/oh-my-posh/themes/) come from [Oh My
Posh](https://github.com/JanDeDobbeleer/oh-my-posh), also released under the MIT License. Every theme except
`jandedobbeleer` starts its top line with the date and time on a 12-hour clock (`Sun Oct 25 03:51:28 AM UTC 2026`):
`bubbles` and `bubblesextra` add it at the left and move the right side of that line to a line of its own when both do
not fit (`"overflow": "break"`), and `emodipt` shows the full date in its bracketed clock instead of only the time, and
the full path (`~/projects/app`) instead of `..` for each parent folder. `jandedobbeleer`, which keeps its clock on the
right, is the upstream file unchanged.
