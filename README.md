<div align="center">
  <img src="docs/img/banner.svg" alt="bootstrap.sh banner" width="100%" />

  [![GitHub repo](https://img.shields.io/badge/github-maxludden%2Fbootstrap-181717?logo=github)](https://github.com/maxludden/bootstrap)
  [![ShellCheck](https://github.com/maxludden/bootstrap/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/maxludden/bootstrap/actions/workflows/shellcheck.yml)
  [![chezmoi](https://img.shields.io/badge/hands%20off%20to-chezmoi-4B91E2)](https://www.chezmoi.io)
  [![1Password](https://img.shields.io/badge/secrets-1Password-0094F5?logo=1password&logoColor=white)](https://developer.1password.com/docs/cli/)
  [![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20WSL2%20Ubuntu-555)](#)
</div>

# bootstrap

The first command I run on a new macOS or Ubuntu (WSL2) machine. It installs the basics, then
hands over to [chezmoi](https://www.chezmoi.io), which clones my public
[dotfiles](https://github.com/maxludden/dotfiles) repo over HTTPS and applies it. Nothing needs
setting up first: no SSH key, token or 1Password. It holds install steps only, never secrets.

## Installation

In Terminal (macOS) or **inside your WSL Ubuntu terminal** (Windows, not PowerShell), run:

```sh
bash -c "$(curl -fsSL https://raw.githubusercontent.com/maxludden/bootstrap/main/bootstrap.sh)"
```

Steps 4 to 6 set up 1Password, commit signing and pushing. They only warn if something is missing,
because the machine is already set up by then. To get them all green:

1. Install [1Password](https://1password.com/downloads) and sign in. In **Settings → Developer**,
   turn on **Integrate with 1Password CLI** and **Use the SSH agent**.
2. **Windows (for WSL):** in an **administrator PowerShell**, install the CLI and stop Windows'
   own SSH agent, which blocks 1Password's:

   ```powershell
   winget install AgileBits.1Password.CLI
   Stop-Service ssh-agent; Set-Service ssh-agent -StartupType Disabled
   ```

   Then turn **Use the SSH agent** off and on in 1Password once.
3. Re-run the script. Finished steps are skipped.

## Usage

| Step | What happens |
| --- | --- |
| 1. Build tools | Xcode Command Line Tools (macOS) or the apt basics (Ubuntu) |
| 2. Homebrew | Homebrew/Linuxbrew, then `gum`, `chezmoi` and `gh` |
| 3. Dotfiles | `chezmoi init --apply https://github.com/maxludden/dotfiles.git` |
| 4. 1Password CLI | Installs `op` (or finds `op.exe` on WSL) and checks you're signed in. Warns only |
| 5. SSH agent | Checks the 1Password SSH agent (commit signing) and that GitHub accepts its key. Warns only |
| 6. GitHub CLI | Signs `gh` in with a token from 1Password (`op://Dev/Homebrew Personal Access Token/token`) or the browser, then `gh auth setup-git` so git can push over HTTPS. Warns only |

Flags: `--dry-run` (change nothing), `--branch <name>` (apply a dotfiles branch), `--plain`
(no spinners or gum), `-h`. Environment: `NO_COLOR`, `DOTFILES_REPO`, `GH_TOKEN_REF`.

The script is safe to re-run. Finished steps are skipped, and every command's output goes to a log
file in `$TMPDIR`.

<div align="center">
  <a href="https://github.com/maxludden/maxludden" style="text-decoration:none; color:inherit;">
    <p>Designed by Max Ludden</p>
  </a>
  <br />
  <a href="https://github.com/maxludden/maxludden" style="text-decoration:none; color:inherit;">
    <img src="docs/img/maxlogo.svg" alt="Max Ludden's Logo" width="20%" />
  </a>
</div>
