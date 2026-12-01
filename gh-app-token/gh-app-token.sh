#!/usr/bin/env bash
# gh-app-token.sh – mint a short-lived GitHub App installation token on the
# host and print it to stdout; runs on macOS bash 3.2 and Linux bash
# Needs: openssl, curl. The private key is read into memory, never written.
set -euo pipefail

VERSION=1.1.0

# ---- Defaults: edit these to suit you (all can be overridden by options/env) ----
DEFAULT_CLIENT_ID=${GH_APP_CLIENT_ID:-}              # e.g. Iv23liXXXXXXXXXXXXXX
DEFAULT_INSTALLATION_ID=${GH_APP_INSTALLATION_ID:-}  # e.g. 12345678
DEFAULT_KEY_FILE=${GH_APP_KEY_FILE:-}                # e.g. ~/.config/gh-app/key.pem
DEFAULT_REPO=                                        # owner/name, e.g. octocat/hello-world
DEFAULT_API_URL=https://api.github.com               # GitHub Enterprise: https://HOST/api/v3
# Permissions requested for the token (JSON object body, without braces)
DEFAULT_PERMISSIONS='"contents":"write","workflows":"write","pull_requests":"write","issues":"write","actions":"write","statuses":"read","metadata":"read"'
# ---------------------------------------------------------------------------------

usage() {
  cat <<'USAGE'
Usage: gh-app-token.sh --client-id <id> --installation-id <id> --key <file|->
                       [--repo <owner/name>] [--api-url <url>]
       gh-app-token.sh --list --client-id <id> --key <file|-> [--api-url <url>]
  --list             diagnose: print the app and its installations (no token)
  --client-id        GitHub App client ID (env GH_APP_CLIENT_ID)
  --installation-id  installation ID of the app (env GH_APP_INSTALLATION_ID)
  --key              private key PEM file, or - for stdin (env GH_APP_KEY_FILE)
  --repo             only repository the token may use (default: DEFAULT_REPO in the script)
  --api-url          REST API base URL (default: __API__)
  -V, --version      print the version
Defaults are variables at the top of the script.

Where to find the values on github.com:
  client ID        Settings > Developer settings > GitHub Apps > your app >
                   General > "Client ID" (About section)
  private key      same page > "Private keys" > Generate a private key
                   (downloads a .pem; chmod 600 it)
  installation ID  Settings > Applications > Installed GitHub Apps > Configure;
                   the number at the end of the URL
                   (.../settings/installations/<id>). For an organization:
                   Org settings > GitHub Apps > Configure. Or run --list.
  repo             owner/name as in the repository URL
Prints the token (valid for 1 hour) to stdout and its expiry to stderr.
Example with an age-encrypted key:
  age -d ~/gh-app-key.pem.age | gh-app-token.sh --client-id Iv1.x \
    --installation-id 123 --key - | gh auth login --with-token
USAGE
}
help() { usage | sed "s|__API__|$DEFAULT_API_URL|"; }

die() { echo "gh-app-token.sh: $*" >&2; exit 1; }

client_id=$DEFAULT_CLIENT_ID inst_id=$DEFAULT_INSTALLATION_ID
key_src=${DEFAULT_KEY_FILE/#\~/$HOME} repo=$DEFAULT_REPO
api=${DEFAULT_API_URL%/} list=0
while [ $# -gt 0 ]; do
  case $1 in
    -h | --help) help; exit 0 ;;
    -V | --version) echo "gh-app-token.sh $VERSION"; exit 0 ;;
    --list) list=1 ;;
    --client-id | --installation-id | --key | --repo | --api-url)
      if [ $# -lt 2 ] || [ -z "$2" ]; then die "$1 needs a value"; fi
      case $1 in
        --client-id) client_id=$2 ;;
        --installation-id) inst_id=$2 ;;
        --key) key_src=$2 ;;
        --repo) repo=$2 ;;
        --api-url) api=${2%/} ;;
      esac
      shift ;;
    *) help >&2; exit 2 ;;
  esac
  shift
done
[ -n "$client_id" ] || die "--client-id is required"
((list)) || [[ $inst_id =~ ^[0-9]+$ ]] || die "--installation-id must be a number"
[ -n "$key_src" ] || die "--key is required"
if ! ((list)); then
  [ -n "$repo" ] || die "--repo is required (or set DEFAULT_REPO in the script)"
  [[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "--repo must be owner/name"
fi
for t in openssl curl; do command -v "$t" >/dev/null || die "$t not found"; done

# Load the key into memory only; a key file must not be readable by others
if [ "$key_src" = - ]; then
  key=$(cat)
else
  [ -f "$key_src" ] || die "key file $key_src not found"
  case $(ls -l "$key_src") in
    -???[!-]* | -??????[!-]*) die "key file $key_src is readable by group or others; chmod 600 it" ;;
  esac
  key=$(cat -- "$key_src")
fi
[[ $key == *"PRIVATE KEY-----"* ]] || die "the key is not a PEM private key"

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# JWT per GitHub docs: RS256, iat 60 s in the past, exp at most 10 min ahead
now=$(date +%s)
header=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
payload=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' \
  $((now - 60)) $((now + 540)) "$client_id" | b64url)
sig=$(printf '%s.%s' "$header" "$payload" |
  openssl dgst -sha256 -sign <(printf '%s\n' "$key") -binary | b64url) ||
  die "signing failed; check the key"
unset key
jwt=$header.$payload.$sig

# GET with the JWT; prints the body, dies on a status other than 200
get() {
  local r c
  r=$(curl -sS -H "Accept: application/vnd.github+json" \
    -H "Authorization: Bearer $jwt" -H "X-GitHub-Api-Version: 2022-11-28" \
    -w '\n%{http_code}' "$api$1") || die "request failed"
  c=${r##*$'\n'}
  [ "$c" = 200 ] || die "GET $1: HTTP $c"
  printf '%s' "${r%$'\n'*}"
}

# Diagnose: the app the key belongs to, and the IDs of its installations;
# GitHub pretty-prints JSON, so the indentation shows which object a line is in
if ((list)); then
  app=$(get /app) || exit 1
  insts=$(get /app/installations) || exit 1
  echo "# GET /app"
  printf '%s\n' "$app" | grep -E '^ {2}"(id|slug|client_id)"' || true
  echo "# GET /app/installations (installation id at 4 spaces, account at 6)"
  printf '%s\n' "$insts" |
    grep -E '^ {4}"(id|app_id|repository_selection)"|^ {6}"login"' || true
  exit 0
fi

# Request a token limited to one repo and the permissions this work needs
body=$(printf '{"repositories":["%s"],"permissions":{%s}}' "${repo#*/}" \
  "$DEFAULT_PERMISSIONS")
resp=$(curl -sS -X POST \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer $jwt" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  -w '\n%{http_code}' -d "$body" \
  "$api/app/installations/$inst_id/access_tokens") || die "request failed"
code=${resp##*$'\n'}
resp=${resp%$'\n'*}
if [ "$code" != 201 ]; then
  msg=$(printf '%s' "$resp" | sed -n 's/.*"message"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  die "GitHub answered HTTP $code: ${msg:-no message}"
fi
token=$(printf '%s' "$resp" | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
expires=$(printf '%s' "$resp" | sed -n 's/.*"expires_at"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
[ -n "$token" ] || die "no token in the response"
echo "gh-app-token.sh: token for $repo expires at ${expires:-unknown}" >&2
printf '%s\n' "$token"

