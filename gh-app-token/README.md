# gh-app-token

`gh-app-token.sh` mints a short-lived (1 hour) GitHub App installation token and prints it to stdout. The expiry goes to stderr. It needs `bash`, `openssl` and `curl`, and runs on macOS (bash 3.2) and Linux. The private key is read into memory and never written to disk.

## Setup

Edit the defaults at the top of the script (`DEFAULT_CLIENT_ID`, `DEFAULT_INSTALLATION_ID`, `DEFAULT_KEY_FILE`, `DEFAULT_REPO`, `DEFAULT_API_URL`, `DEFAULT_PERMISSIONS`), or pass options. The first three can also come from the environment: `GH_APP_CLIENT_ID`, `GH_APP_INSTALLATION_ID`, `GH_APP_KEY_FILE`.

## Where to find the values on github.com

- **Client ID**: Settings > Developer settings > GitHub Apps > your app > General > About.
- **Private key**: same page > Private keys > Generate a private key. Run `chmod 600` on the downloaded `.pem`.
- **Installation ID**: Settings > Applications > Installed GitHub Apps > Configure. It is the number at the end of the URL (`.../settings/installations/<id>`). For an organization, use Org settings > GitHub Apps > Configure. `--list` also prints it.
- **Repo**: `owner/name`, as in the repository URL.

## Usage

```sh
gh-app-token.sh --client-id <id> --installation-id <id> --key <file|-> --repo <owner/name>
gh-app-token.sh --list --client-id <id> --key <file|->   # show app and installations
gh-app-token.sh --version
```

With an age-encrypted key:

```sh
age -d ~/gh-app-key.pem.age | gh-app-token.sh --client-id <id> \
  --installation-id <id> --repo <owner/name> --key - | gh auth login --with-token
```

See `gh-app-token.sh --help` for all options.
