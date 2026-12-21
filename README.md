<div align="center">
  <img src="docs/img/banner.svg" alt="bootstrap.sh banner" width="100%" />

  [![GitHub repo](https://img.shields.io/badge/github-maxludden%2Fbootstrap-181717?logo=github)](https://github.com/maxludden/bootstrap)
  [![ShellCheck](https://github.com/maxludden/bootstrap/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/maxludden/bootstrap/actions/workflows/shellcheck.yml)
  [![chezmoi](https://img.shields.io/badge/hands%20off%20to-chezmoi-4B91E2)](https://www.chezmoi.io)
  [![1Password](https://img.shields.io/badge/secrets-1Password-0094F5?logo=1password&logoColor=white)](https://developer.1password.com/docs/cli/)
  [![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20WSL2%20Ubuntu-555)](#)
</div>

# bootstrap

The first command I run on a new macOS or Ubuntu (WSL2) machine. It gets GitHub access from
1Password, then hands over to [chezmoi](https://www.chezmoi.io), which applies my private
dotfiles repo. The script is public because a fresh machine can't download from a private repo
yet. It holds install steps only, never secrets.

## Installation

Where each step runs:

- **macOS:** everything runs in Terminal.
- **Windows 11 + WSL2:** step 1 runs in Windows (the 1Password app and an administrator
  PowerShell). Step 2 runs **inside your WSL Ubuntu terminal**, not PowerShell.

1. Install [1Password](https://1password.com/downloads) and sign in. In **Settings → Developer**,
   turn on **Integrate with 1Password CLI** and **Use the SSH agent**.
   - **Windows (for WSL):** in an **administrator PowerShell**, install the CLI and stop Windows'
     own SSH agent, which blocks 1Password's:

     ```powershell
     winget install AgileBits.1Password.CLI
     Stop-Service ssh-agent; Set-Service ssh-agent -StartupType Disabled
     ```

     Then turn **Use the SSH agent** off and on in 1Password once.
   - Your GitHub SSH key must be on GitHub as an **Authentication** key
     ([github.com/settings/keys](https://github.com/settings/keys)), not only a Signing key.
2. In Terminal (macOS) or your WSL Ubuntu terminal (Windows), run:

   ```sh
   bash -c "$(curl -fsSL https://raw.githubusercontent.com/maxludden/bootstrap/main/bootstrap.sh)"
   ```

## Usage

| Step | What happens |
| --- | --- |
| 1. Build tools | Xcode Command Line Tools (macOS) or the apt basics (Ubuntu) |
| 2. Homebrew | Homebrew/Linuxbrew, then `gum`, `chezmoi` and `gh` |
| 3. 1Password CLI | Installs `op` (or finds `op.exe` on WSL) and checks you're signed in |
| 4. GitHub over SSH | Uses the 1Password SSH agent, trusts github.com's published host keys, tests the login |
| 5. GitHub CLI | Signs `gh` in with a token from 1Password (`op://Dev/Homebrew Personal Access Token/token`), or the browser |
| 6. Dotfiles | `chezmoi init --apply git@github.com:maxludden/dotfiles.git` |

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
