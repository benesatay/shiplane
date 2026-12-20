# Shiplane

Shiplane is a menu bar app for macOS. It shows every work item in your repos moving as a packet through the
commit → push → PR → merge → release stations, and alerts you when a session stalls at one of them.

- Lists all your GitHub and Bitbucket Cloud repos, sorted by last activity. Each row expands, and only one is open at a time.
- Local work includes pending changes and unpushed commits on the default branch. Expand a repository to see recent Claude Code and Codex sessions and the files Git reports as changed.
- Shiplane queries the local Codex index by exact checkout path and uses Claude's project folder. It looks for successful patch and file edit records in the last 2 MB per session since the latest commit, up to 24 hours back. These records show who edited a path, without claiming ownership of surviving lines. Missing evidence stays unknown. Multiple recorded editors are listed together.
- For tracked apps, Shiplane compares the executable SHA-256 with the single available `.git/delivery-installed.json` receipt across the configured repos. A `.git/delivery-pending` marker takes priority. Without a usable receipt the match is unknown. The separate check for code changes since the build still ignores Markdown-only changes.
- The menu icon warns when work stalls or a build is out of date.

## Setup

```bash
./build.sh
```

The build goes to `~/Applications/Shiplane.app` and launches. It needs Xcode and macOS 14 or later.

On first launch, if the signed-in GitHub CLI (`gh`) is present it is used. On a Mac without it, add a
GitHub access token with repo read permission under Settings → Accounts; the token is stored only in the Keychain.
For Bitbucket Cloud, create an Atlassian API token with the `read:user`, `read:workspace`, `read:repository` and
`read:pullrequest` scopes and add it with your Atlassian email under Settings → Bitbucket; it is also kept only in the
Keychain. Bitbucket allows about 1000 calls an hour, so its repo list is reused for two minutes and repo details until
the repo changes or ten minutes pass.
Scanned folders and app tracking are also set in Settings. They are saved to
`~/Library/Application Support/Shiplane/config.json`.

## Development

```bash
swift test
Shiplane.app/Contents/MacOS/Shiplane --dump
```

`--dump` prints a single refresh without the UI. `--snapshot <png> [--expand <repo>]` saves a picture of the panel.
