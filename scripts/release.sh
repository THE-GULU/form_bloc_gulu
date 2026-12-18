#!/usr/bin/env bash
set -euo pipefail

# Git-flow version bump and release script for form_bloc_gulu.
# Uses pure git commands (no git-flow CLI dependency) and matches the
# repository's branch/tag conventions (develop, master, release/<name>).

FFB_PUBSPEC="packages/flutter_form_bloc/pubspec.yaml"
FB_PUBSPEC="packages/form_bloc/pubspec.yaml"

PACKAGE=""
BUMP=""
PUSH=false
NO_FETCH=false
DRY_RUN=false
ASSUME_YES=false

usage() {
  cat <<'EOF'
Usage: ./scripts/release.sh [options]

Options:
  -p, --package <name>   Package to bump: flutter_form_bloc | form_bloc | both
  -b, --bump <type>      Bump type or version: patch | minor | major | X.Y.Z
      --push             Push master, develop, and tag to origin after release
      --no-fetch         Skip fetching from origin before pre-flight checks
      --dry-run          Preview version changes and git commands without executing
  -y, --yes              Skip interactive confirmation prompts
  -h, --help             Show this help message

Examples:
  ./scripts/release.sh
  ./scripts/release.sh --package flutter_form_bloc --bump patch --dry-run
  ./scripts/release.sh -p both -b minor --push
  ./scripts/release.sh -p form_bloc -b 0.30.7
EOF
}

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '%s\n' "$*"
}

warn() {
  printf 'Warning: %s\n' "$*" >&2
}

is_semver() {
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

read_version() {
  local file="$1"
  local ver
  ver="$(awk '/^version:[[:space:]]*/ { sub(/^version:[[:space:]]*/, ""); sub(/[[:space:]]*$/, ""); print; exit }' "$file")"
  if [[ -z "$ver" ]]; then
    die "Could not read version from $file"
  fi
  printf '%s' "$ver"
}

compute_next_version() {
  local current="$1"
  local bump="$2"

  if is_semver "$bump"; then
    printf '%s' "$bump"
    return 0
  fi

  local base="${current%%+*}"
  base="${base%%-*}"
  if ! is_semver "$base"; then
    die "Current version '$current' is not a valid X.Y.Z semver"
  fi

  local major minor patch
  IFS='.' read -r major minor patch <<< "$base"

  case "$bump" in
    patch)
      patch=$((patch + 1))
      ;;
    minor)
      minor=$((minor + 1))
      patch=0
      ;;
    major)
      major=$((major + 1))
      minor=0
      patch=0
      ;;
    *)
      die "Invalid bump value '$bump'. Expected patch, minor, major, or X.Y.Z"
      ;;
  esac

  printf '%s.%s.%s' "$major" "$minor" "$patch"
}

update_pubspec_version() {
  local file="$1"
  local new_version="$2"
  local tmp_file
  tmp_file="$(mktemp "${file}.XXXXXX")"

  awk -v ver="$new_version" '
    !done && /^version:[[:space:]]*/ {
      print "version: " ver
      done = 1
      next
    }
    { print }
    END {
      if (!done) {
        exit 2
      }
    }
  ' "$file" > "$tmp_file" || {
    rm -f "$tmp_file"
    die "Failed to update version line in $file"
  }

  mv "$tmp_file" "$file"

  local actual
  actual="$(read_version "$file")"
  if [[ "$actual" != "$new_version" ]]; then
    die "Verification failed for $file: expected '$new_version', got '$actual'"
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--package)
      [[ $# -ge 2 ]] || die "Missing argument for $1"
      PACKAGE="$2"
      shift 2
      ;;
    -b|--bump)
      [[ $# -ge 2 ]] || die "Missing argument for $1"
      BUMP="$2"
      shift 2
      ;;
    --push)
      PUSH=true
      shift
      ;;
    --no-fetch)
      NO_FETCH=true
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -y|--yes)
      ASSUME_YES=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (use --help for usage)"
      ;;
  esac
done

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || die "Not inside a git repository"
cd "$REPO_ROOT"

[[ -f "$FFB_PUBSPEC" ]] || die "Missing $FFB_PUBSPEC"
[[ -f "$FB_PUBSPEC" ]] || die "Missing $FB_PUBSPEC"

# Pre-flight: working tree cleanliness
if [[ -n "$(git status --porcelain)" ]]; then
  if [[ "$DRY_RUN" == true ]]; then
    warn "[DRY-RUN] Working tree is not clean (a real release will abort until changes are committed or stashed)."
  else
    die "Working tree is not clean. Commit or stash your changes before running a release."
  fi
fi

# Pre-flight: required local branches
git show-ref --verify --quiet refs/heads/develop || die "Local branch 'develop' does not exist."
git show-ref --verify --quiet refs/heads/master || die "Local branch 'master' does not exist."

# Pre-flight: remote sync check
HAS_ORIGIN=false
if git remote get-url origin >/dev/null 2>&1; then
  HAS_ORIGIN=true
  if [[ "$NO_FETCH" == false ]]; then
    info "Fetching latest refs and tags from origin..."
    git fetch origin --tags
  fi

  for branch in develop master; do
    if git show-ref --verify --quiet "refs/remotes/origin/$branch"; then
      behind="$(git rev-list --count "${branch}..origin/${branch}")"
      if [[ "$behind" -gt 0 ]]; then
        if [[ "$DRY_RUN" == true ]]; then
          warn "[DRY-RUN] Local '$branch' is behind 'origin/$branch' by $behind commit(s)."
        else
          die "Local '$branch' is behind 'origin/$branch' by $behind commit(s). Pull/sync first."
        fi
      fi
    fi
  done
fi

CUR_FFB_VERSION="$(read_version "$FFB_PUBSPEC")"
CUR_FB_VERSION="$(read_version "$FB_PUBSPEC")"

# Interactive package selection if not provided
if [[ -z "$PACKAGE" ]]; then
  if [[ "$ASSUME_YES" == true ]]; then
    PACKAGE="flutter_form_bloc"
  else
    info ""
    info "Current package versions:"
    info "  1) flutter_form_bloc  ($CUR_FFB_VERSION)"
    info "  2) form_bloc          ($CUR_FB_VERSION)"
    info "  3) both"
    printf 'Select package to bump [1]: '
    read -r pkg_choice
    case "${pkg_choice:-1}" in
      1|flutter_form_bloc) PACKAGE="flutter_form_bloc" ;;
      2|form_bloc)         PACKAGE="form_bloc" ;;
      3|both)              PACKAGE="both" ;;
      *) die "Invalid package selection: '$pkg_choice'" ;;
    esac
  fi
fi

case "$PACKAGE" in
  flutter_form_bloc|form_bloc|both) ;;
  *) die "Invalid --package value '$PACKAGE'. Expected flutter_form_bloc, form_bloc, or both." ;;
esac

# Interactive bump selection if not provided
if [[ -z "$BUMP" ]]; then
  if [[ "$ASSUME_YES" == true ]]; then
    BUMP="patch"
  else
    info ""
    info "Select version bump:"
    info "  1) patch"
    info "  2) minor"
    info "  3) major"
    info "  4) custom (X.Y.Z)"
    printf 'Choose bump type [1]: '
    read -r bump_choice
    case "${bump_choice:-1}" in
      1|patch) BUMP="patch" ;;
      2|minor) BUMP="minor" ;;
      3|major) BUMP="major" ;;
      4|custom)
        printf 'Enter explicit version (X.Y.Z): '
        read -r BUMP
        ;;
      *)
        if is_semver "$bump_choice"; then
          BUMP="$bump_choice"
        else
          die "Invalid bump selection: '$bump_choice'"
        fi
        ;;
    esac
  fi
fi

NEW_FFB_VERSION=""
NEW_FB_VERSION=""
FILES_TO_UPDATE=()

case "$PACKAGE" in
  flutter_form_bloc)
    NEW_FFB_VERSION="$(compute_next_version "$CUR_FFB_VERSION" "$BUMP")"
    FILES_TO_UPDATE=("$FFB_PUBSPEC")
    RELEASE_NAME="$NEW_FFB_VERSION"
    TAG="$NEW_FFB_VERSION"
    ;;
  form_bloc)
    NEW_FB_VERSION="$(compute_next_version "$CUR_FB_VERSION" "$BUMP")"
    FILES_TO_UPDATE=("$FB_PUBSPEC")
    RELEASE_NAME="form_bloc-$NEW_FB_VERSION"
    TAG="form_bloc-$NEW_FB_VERSION"
    ;;
  both)
    NEW_FFB_VERSION="$(compute_next_version "$CUR_FFB_VERSION" "$BUMP")"
    NEW_FB_VERSION="$(compute_next_version "$CUR_FB_VERSION" "$BUMP")"
    FILES_TO_UPDATE=("$FFB_PUBSPEC" "$FB_PUBSPEC")
    RELEASE_NAME="$NEW_FFB_VERSION"
    TAG="$NEW_FFB_VERSION"
    ;;
esac

RELEASE_BRANCH="release/$RELEASE_NAME"

# Validate target tag and branch do not already exist
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
  die "Git tag '$TAG' already exists."
fi
if git show-ref --verify --quiet "refs/heads/$RELEASE_BRANCH"; then
  die "Local branch '$RELEASE_BRANCH' already exists."
fi

# Print summary
info ""
info "=== Release Summary ==="
info "  Package(s):     $PACKAGE"
if [[ -n "$NEW_FFB_VERSION" ]]; then
  info "  flutter_form_bloc: $CUR_FFB_VERSION -> $NEW_FFB_VERSION"
fi
if [[ -n "$NEW_FB_VERSION" ]]; then
  info "  form_bloc:         $CUR_FB_VERSION -> $NEW_FB_VERSION"
fi
info "  Release branch: $RELEASE_BRANCH"
info "  Git tag:        $TAG"
if [[ "$PUSH" == true ]]; then
  info "  Push to origin: yes (--push)"
else
  info "  Push to origin: no (local only unless confirmed)"
fi
info "======================="
info ""

if [[ "$DRY_RUN" == true ]]; then
  info "[DRY-RUN] Planned actions:"
  info "  1. git checkout develop"
  info "  2. git checkout -b $RELEASE_BRANCH"
  if [[ -n "$NEW_FFB_VERSION" ]]; then
    info "  3. Update $FFB_PUBSPEC: version: $CUR_FFB_VERSION -> $NEW_FFB_VERSION"
  fi
  if [[ -n "$NEW_FB_VERSION" ]]; then
    info "  3. Update $FB_PUBSPEC: version: $CUR_FB_VERSION -> $NEW_FB_VERSION"
  fi
  info "  4. git add ${FILES_TO_UPDATE[*]}"
  info "  5. git commit -m \"chore: update version to $RELEASE_NAME\""
  info "  6. git checkout master"
  info "  7. git merge --no-ff $RELEASE_BRANCH -m \"Merge branch '$RELEASE_BRANCH'\""
  info "  8. git tag -a $TAG -m \"Tagging $TAG\""
  info "  9. git checkout develop"
  info " 10. git merge --no-ff $TAG -m \"Merge tag '$TAG' into develop\""
  info " 11. git branch -d $RELEASE_BRANCH"
  if [[ "$PUSH" == true ]]; then
    info " 12. git push origin master develop $TAG"
  fi
  exit 0
fi

if [[ "$ASSUME_YES" == false ]]; then
  printf 'Proceed with git-flow release? [y/N]: '
  read -r confirm
  case "$confirm" in
    y|Y|yes|YES) ;;
    *)
      info "Release cancelled."
      exit 0
      ;;
  esac
fi

on_error() {
  local exit_code=$?
  printf '\nRelease failed (exit code %d). Inspect "git status" and branches before retrying.\n' "$exit_code" >&2
  exit "$exit_code"
}
trap on_error ERR

info "Starting git-flow release $RELEASE_BRANCH..."
git checkout develop
git checkout -b "$RELEASE_BRANCH"

if [[ -n "$NEW_FFB_VERSION" ]]; then
  update_pubspec_version "$FFB_PUBSPEC" "$NEW_FFB_VERSION"
fi
if [[ -n "$NEW_FB_VERSION" ]]; then
  update_pubspec_version "$FB_PUBSPEC" "$NEW_FB_VERSION"
fi

git add "${FILES_TO_UPDATE[@]}"
git commit -m "chore: update version to $RELEASE_NAME"

git checkout master
git merge --no-ff "$RELEASE_BRANCH" -m "Merge branch '$RELEASE_BRANCH'"
git tag -a "$TAG" -m "Tagging $TAG"

git checkout develop
git merge --no-ff "$TAG" -m "Merge tag '$TAG' into develop"

git branch -d "$RELEASE_BRANCH"

trap - ERR

info ""
info "Git-flow release '$TAG' completed locally!"

if [[ "$PUSH" == true ]]; then
  [[ "$HAS_ORIGIN" == true ]] || die "Cannot push: remote 'origin' is not configured."
  info "Pushing master, develop, and tag '$TAG' to origin..."
  git push origin master develop "$TAG"
  info "Push complete."
elif [[ "$ASSUME_YES" == false && "$HAS_ORIGIN" == true ]]; then
  printf "Push master, develop, and tag '%s' to origin now? [y/N]: " "$TAG"
  read -r push_confirm
  case "$push_confirm" in
    y|Y|yes|YES)
      git push origin master develop "$TAG"
      info "Push complete."
      ;;
    *)
      info "Skipped push. When ready, run:"
      info "  git push origin master develop $TAG"
      ;;
  esac
else
  info "When ready to push, run:"
  info "  git push origin master develop $TAG"
fi
