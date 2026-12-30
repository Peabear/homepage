#!/bin/bash

# stops script in case of error
set -e

# ========================================================
# CONFIGURATION: Versions to ignore
# Add exact versions (e.g. "4.1.0") or prefixes/patterns
# ========================================================
IGNORED_VERSIONS=(
  "4.1.0"
  "4.1.0-preview1"
  "4.1.0-preview2"
)

# Helper function to check if a version is in IGNORED_VERSIONS
is_ignored() {
  local ver="$1"
  for ignored in "${IGNORED_VERSIONS[@]}"; do
    if [[ "$ver" == "$ignored" ]]; then
      return 0
    fi
  done
  return 1
}

# Filter a newline-separated list of versions against IGNORED_VERSIONS
filter_ignored_versions() {
  while IFS= read -r ver; do
    if [ -n "$ver" ] && ! is_ignored "$ver"; then
      echo "$ver"
    fi
  done
}

# fetch latest release tag of 'ruby/setup-ruby' via API
echo "Fetching latest release from GitHub API..."
LATEST_RELEASE_TAG=$(curl -s "https://api.github.com/repos/ruby/setup-ruby/releases" | \
  grep -oP '"tag_name":\s*"\K[^"]+' | \
  grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | \
  head -n 1)
if [ -z "$LATEST_RELEASE_TAG" ]; then
  echo "[ERROR] Could not fetch data from the ruby/setup-ruby repository."
  exit 1
fi
echo "--------------------------------------------------------"
echo "GitHub Actions Setup Ruby"
echo "--------------------------------------------------------"
echo "Repository:            https://github.com/ruby/setup-ruby"
echo "Latest Release Tag:    $LATEST_RELEASE_TAG"
echo "Ignored Versions:      ${IGNORED_VERSIONS[*]:-none}"
echo "--------------------------------------------------------"

# fetch README of latest release and extract section 'Supported Versions'
SUPPORTED_SECTION=$(curl -s "https://raw.githubusercontent.com/ruby/setup-ruby/${LATEST_RELEASE_TAG}/README.md" | \
 awk '
    /### Supported Versions/ { flag=1; next } 
    /^#[#[:space:]]*/ && flag { exit } 
    flag { print }
  ')
if [ -z "$SUPPORTED_SECTION" ]; then
  echo "[ERROR] Could not locate the section 'Supported Versions' inside the README.md."
  exit 1
fi
echo -e "Supported Versions:\n"
echo "$SUPPORTED_SECTION"
echo "--------------------------------------------------------"

# Extract supported Ruby versions from README
SUPPORTED_RUBY_VERSIONS=$(echo "$SUPPORTED_SECTION" | \
  grep -i "ruby" | \
  grep "until" | \
  awk -F'|' '{print $3}' | \
  sed -E 's/^[^0-9]*//; s/[[:space:]]*$//')
if [ -z "$SUPPORTED_RUBY_VERSIONS" ]; then
  echo "[ERROR] Could not locate the supported Ruby version"
  exit 1
fi
echo "Supported Ruby Versions (README):"
echo "$SUPPORTED_RUBY_VERSIONS"
echo "--------------------------------------------------------"

# Extract all version numbers from the README table cell
README_VERSIONS=$(echo "$SUPPORTED_RUBY_VERSIONS" | awk '
  {
    gsub(/[,|`]/, " ")
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9]+)?$/ || $i ~ /^[0-9]+\.[0-9]+$/) {
        print $i
      }
    }
  }
' | sort -V)

RAW_HIGHEST_README=$(echo "$README_VERSIONS" | tail -n 1)

# If the top version from README is ignored (e.g., "until 4.1.0" hides "4.0.10"),
# fall back to ruby-builder-versions.json in the same release tag, extracting ONLY the "ruby" (MRI) array.
if is_ignored "$RAW_HIGHEST_README"; then
  echo "[INFO] Top README version ($RAW_HIGHEST_README) is on the ignore list."
  echo "[INFO] Fetching CRuby (MRI) versions from ruby-builder-versions.json..."
  ALL_VERSIONS=$(curl -s "https://raw.githubusercontent.com/ruby/setup-ruby/${LATEST_RELEASE_TAG}/ruby-builder-versions.json" | \
    python3 -c 'import sys, json; print("\n".join(json.load(sys.stdin).get("ruby", [])))' | \
    grep -E '^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9]+)?$' | \
    sort -uV)
else
  ALL_VERSIONS="$README_VERSIONS"
fi

# Apply ignore filter and pick the highest remaining version
HIGHEST_RUBY_VERSION=$(echo "$ALL_VERSIONS" | filter_ignored_versions | tail -n 1)

if [ -z "$HIGHEST_RUBY_VERSION" ]; then
  echo "[ERROR] Could not identify any valid non-ignored Ruby version numbers."
  exit 1
fi
echo "Highest valid Ruby version found: $HIGHEST_RUBY_VERSION"

# print collected version information
echo ""
echo "========================================================"
echo "Repository:            https://github.com/ruby/setup-ruby"
echo "Latest Release Tag:    $LATEST_RELEASE_TAG"
echo "Ignored Versions:      ${IGNORED_VERSIONS[*]:-none}"
echo "--------------------------------------------------------"
echo "Highest Ruby version:  $HIGHEST_RUBY_VERSION"
echo "========================================================"

# extract local .ruby-version file
if [ ! -f .ruby-version ]; then
  echo "[CRITICAL ERROR] Local '.ruby-version' file is missing!"
  exit 1
fi
LOCAL_VERSION=$(cat .ruby-version | tr -d '[:space:]')
echo "Local version (.ruby-version): $LOCAL_VERSION"
echo "--------------------------------------------------------"

# Exact Match Check
if [ "$LOCAL_VERSION" == "$HIGHEST_RUBY_VERSION" ]; then
  echo "[SUCCESS] Perfect! Local version matches the highest allowed pipeline support ($HIGHEST_RUBY_VERSION)."
  exit 0
fi

# If neither condition met, trigger the mismatch error
echo "[CRITICAL ERROR] Ruby version mismatch detected!"
echo "Highest pipeline support: $HIGHEST_RUBY_VERSION"
echo "Local environment:        $LOCAL_VERSION"
echo "Build aborted to prevent configuration mismatches."
exit 1
