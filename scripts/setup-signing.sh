#!/usr/bin/env bash
#
# Creates a local code-signing identity so macOS keeps TaskBar's privacy permissions
# (microphone, system audio, screen recording, calendar) across rebuilds.
#
# An ad-hoc signature changes with every build, and macOS ties permissions to the signature,
# so it asks again each time. A certificate, even a self-signed one, gives every build the same
# identity. scripts/build.sh uses this identity automatically once it exists.
#
# Usage: scripts/setup-signing.sh [--status] [--remove]
#
# What it touches, all of it removable with --remove:
#   ~/.taskbar-signing/signing.keychain-db   a keychain holding only this certificate and key
#   ~/.taskbar-signing/password              that keychain's random password (mode 0600)
#   the user keychain search list            gains the keychain above
#
# The login keychain is never touched and no password is ever asked for. The certificate is
# self-signed: it is good for running your own builds, not for distributing the app.

set -euo pipefail

IDENTITY="TaskBar Local Signing"
SIGNING_DIR="${TASKBAR_SIGNING_DIR:-$HOME/.taskbar-signing}"
KEYCHAIN="$SIGNING_DIR/signing.keychain-db"
PASSWORD_FILE="$SIGNING_DIR/password"
OPENSSL=/usr/bin/openssl

step() { printf '\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$1"; }

# Prints the user's keychain search list, one unquoted path per line.
search_list() {
  security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//'
}

# Rewrites the search list from stdin (one path per line), dropping or keeping ours.
write_search_list() {
  local keychains=()
  local line
  while IFS= read -r line; do
    [[ -n "$line" ]] && keychains+=("$line")
  done
  security list-keychains -d user -s "${keychains[@]}"
}

has_identity() {
  [[ -f "$KEYCHAIN" ]] && security find-certificate -c "$IDENTITY" "$KEYCHAIN" > /dev/null 2>&1
}

status() {
  if has_identity; then
    echo "Local signing identity \"$IDENTITY\" is set up in $KEYCHAIN"
    security find-certificate -c "$IDENTITY" -Z "$KEYCHAIN" | awk '/SHA-1/ {print "  certificate SHA-1: " $3}'
    return 0
  fi
  echo "No local signing identity. Builds are ad-hoc signed."
  return 1
}

remove() {
  step "Removing the local signing identity"
  search_list | grep -vxF "$KEYCHAIN" | write_search_list
  if [[ -f "$KEYCHAIN" ]]; then
    security delete-keychain "$KEYCHAIN"
  fi
  rm -rf "$SIGNING_DIR"
  echo "Removed. Builds are ad-hoc signed again, and macOS will ask for permissions after each one."
}

create() {
  if has_identity; then
    status
    return 0
  fi

  step "Creating a self-signed code-signing certificate"
  local work
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' RETURN

  cat > "$work/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

  # The system OpenSSL writes the PKCS#12 format the `security` tool can import.
  "$OPENSSL" req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 \
    -config "$work/openssl.cnf" -keyout "$work/key.pem" -out "$work/cert.pem" 2> /dev/null
  local transfer_password
  transfer_password="$("$OPENSSL" rand -hex 16)"
  "$OPENSSL" pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$IDENTITY" \
    -out "$work/identity.p12" -passout "pass:$transfer_password"

  step "Creating a keychain for it"
  mkdir -p "$SIGNING_DIR"
  chmod 700 "$SIGNING_DIR"
  local password
  password="$("$OPENSSL" rand -hex 24)"
  (umask 077 && printf '%s' "$password" > "$PASSWORD_FILE")

  rm -f "$KEYCHAIN"
  security create-keychain -p "$password" "$KEYCHAIN"
  # No timeout and no lock on sleep; build.sh unlocks it again after a restart.
  security set-keychain-settings "$KEYCHAIN"
  security unlock-keychain -p "$password" "$KEYCHAIN"
  security import "$work/identity.p12" -k "$KEYCHAIN" -P "$transfer_password" -T /usr/bin/codesign > /dev/null
  # Lets codesign use the key without a confirmation dialog.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$KEYCHAIN" > /dev/null

  # Appended, so the login keychain stays first and stays the default.
  { search_list | grep -vxF "$KEYCHAIN"; echo "$KEYCHAIN"; } | write_search_list

  step "Done"
  status
  echo "Next: make app. macOS asks for each permission once more, then remembers it across builds."
}

case "${1:-}" in
  "") create ;;
  --status) status ;;
  --remove) remove ;;
  -h | --help)
    sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    ;;
  *)
    echo "error: unknown option '$1' (try --help)" >&2
    exit 64
    ;;
esac
