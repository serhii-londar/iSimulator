#!/usr/bin/env bash

# ==============================================================================
# iSimulator Release Build & GitHub Publish Script
# ==============================================================================
# Usage:
#   ./scripts/publish_release.sh <version> [options]
#
# Examples:
#   ./scripts/publish_release.sh 3.4.0
#   ./scripts/publish_release.sh v3.4.0 --draft
#   ./scripts/publish_release.sh 3.4.0 --notes "Added new feature X"
#   ./scripts/publish_release.sh 3.4.0 --dry-run
# ==============================================================================

set -eo pipefail

if [ -z "${BASH_VERSION:-}" ]; then
    exec /usr/bin/env bash "$0" "$@"
fi

# Print styled messages
info() { echo -e "\033[1;34m[INFO]\033[0m $*"; }
success() { echo -e "\033[1;32m[SUCCESS]\033[0m $*"; }
warn() { echo -e "\033[1;33m[WARNING]\033[0m $*"; }
error() { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

# Usage help
show_help() {
    cat << EOF
Usage: $(basename "$0") [version] [options]

Interactively selects or uses the provided version, updates the Xcode project
version, commits and pushes the change, creates/pushes a Git tag, builds
iSimulator macOS app in Release mode, packages it into a zip file, and
publishes a new release on GitHub.

Arguments:
  [version]             Optional. Target release version (e.g. 4.0.0 or v4.0.0).
                        If omitted, checks GitHub tags and suggests patch, minor,
                        or major version increments.

Options:
  --notes <text>          Release notes text
  --notes-file <file>     Path to file containing release notes
  --draft                 Save release as draft on GitHub
  --prerelease            Mark release as pre-release on GitHub
  --skip-tag              Skip git tag creation and pushing
  --override-tag          Override existing local/remote git tag (and replace existing GitHub release)
  --force-tag             Alias for --override-tag
  --sign-identity <name>  Developer ID Application signing identity (or set DEVELOPER_ID_APPLICATION)
  --notarize              Notarize and staple the app using xcrun notarytool
  --dry-run               Build and package without committing, tagging, or creating GitHub release
  -h, --help              Show this help message

Notarization Environment Variables:
  DEVELOPER_ID_APPLICATION   Signing identity (e.g. "Developer ID Application: Name (TEAMID)")
  Option 1 (App Store Connect API Key):
    NOTARY_KEY_ID            App Store Connect API Key ID
    NOTARY_ISSUER_ID         App Store Connect Issuer ID
    NOTARY_KEY_PATH          Path to .p8 private key file (or NOTARY_KEY_BASE64)
  Option 2 (Apple ID):
    APPLE_ID                 Apple ID email
    APPLE_TEAM_ID            Apple Developer Team ID
    APPLE_APP_PASSWORD       App-specific password
  Option 3 (Keychain Profile):
    NOTARY_KEYCHAIN_PROFILE  Profile name stored via 'xcrun notarytool store-credentials'

Examples:
  ./scripts/publish_release.sh                # Auto-detects version from Xcode project
  ./scripts/publish_release.sh 4.0.0
  ./scripts/publish_release.sh --dry-run
EOF
    exit 0
}

# Parse parameters
VERSION=""
RELEASE_NOTES=""
RELEASE_NOTES_FILE=""
IS_DRAFT=false
IS_PRERELEASE=false
SKIP_TAG=false
OVERRIDE_TAG=false
DRY_RUN=false
SIGN_IDENTITY="${DEVELOPER_ID_APPLICATION:-}"
NOTARIZE=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --notes)
            RELEASE_NOTES="$2"
            shift 2
            ;;
        --notes-file)
            RELEASE_NOTES_FILE="$2"
            shift 2
            ;;
        --draft)
            IS_DRAFT=true
            shift
            ;;
        --prerelease)
            IS_PRERELEASE=true
            shift
            ;;
        --skip-tag)
            SKIP_TAG=true
            shift
            ;;
        --override-tag|--force-tag)
            OVERRIDE_TAG=true
            shift
            ;;
        --sign-identity)
            SIGN_IDENTITY="$2"
            shift 2
            ;;
        --notarize)
            NOTARIZE=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -*)
            error "Unknown option: $1. Use --help for usage instructions."
            ;;
        *)
            if [[ -z "$VERSION" ]]; then
                VERSION="$1"
            else
                error "Unexpected argument: $1"
            fi
            shift
            ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PBXPROJ_PATH="$REPO_ROOT/iSimulator.xcodeproj/project.pbxproj"
BUILD_DIR="$REPO_ROOT/build"

cd "$REPO_ROOT"

command -v git >/dev/null 2>&1 || error "git is required but not installed."

get_latest_github_tag() {
    local remote_tags=""
    if remote_tags=$(git ls-remote --tags --refs origin 2>/dev/null | awk -F'/' '{print $NF}'); then
        :
    else
        warn "Could not fetch tags from remote 'origin'. Falling back to local git tags."
        remote_tags=$(git tag -l 2>/dev/null || true)
    fi
    echo "$remote_tags" | sed 's/^v//' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1
}

if [[ -z "$VERSION" ]]; then
    if [[ ! -t 0 ]]; then
        error "Version argument omitted in non-interactive mode. Usage: ./scripts/publish_release.sh [version]"
    fi

    info "Checking GitHub tags on origin..."
    LATEST_TAG_VERSION=$(get_latest_github_tag)
    PROJECT_VERSION=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' "$PBXPROJ_PATH" 2>/dev/null | head -n 1 | tr -d ' ')

    if [[ -n "$LATEST_TAG_VERSION" ]]; then
        BASE_VERSION="$LATEST_TAG_VERSION"
        info "Latest GitHub tag: v${LATEST_TAG_VERSION}${PROJECT_VERSION:+ (Xcode MARKETING_VERSION: $PROJECT_VERSION)}"
    elif [[ -n "$PROJECT_VERSION" ]]; then
        BASE_VERSION="$PROJECT_VERSION"
        warn "No semver tags found on GitHub. Using Xcode MARKETING_VERSION: $PROJECT_VERSION"
    else
        BASE_VERSION="0.0.0"
        warn "No tags or MARKETING_VERSION found. Starting from 0.0.0."
    fi

    if [[ ! "$BASE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        error "Cannot compute semver suggestions from base version '$BASE_VERSION'. Please pass version explicitly."
    fi

    IFS='.' read -r MAJOR MINOR PATCH <<< "$BASE_VERSION"
    PATCH_VERSION="${MAJOR}.${MINOR}.$((PATCH + 1))"
    MINOR_VERSION="${MAJOR}.$((MINOR + 1)).0"
    MAJOR_VERSION="$((MAJOR + 1)).0.0"

    echo ""
    echo "Select next release version:"
    echo "  1) Patch  (${PATCH_VERSION})"
    echo "  2) Minor  (${MINOR_VERSION})"
    echo "  3) Major  (${MAJOR_VERSION})"
    echo "  4) Custom version"
    read -r -p "Enter choice [1-4] or version (default: 1): " VERSION_CHOICE

    case "${VERSION_CHOICE:-1}" in
        1)
            VERSION="$PATCH_VERSION"
            ;;
        2)
            VERSION="$MINOR_VERSION"
            ;;
        3)
            VERSION="$MAJOR_VERSION"
            ;;
        4)
            read -r -p "Enter custom version (e.g. ${PATCH_VERSION}): " VERSION
            ;;
        *)
            if [[ "$VERSION_CHOICE" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+([-.+].*)?$ ]]; then
                VERSION="$VERSION_CHOICE"
            else
                error "Invalid selection: '$VERSION_CHOICE'"
            fi
            ;;
    esac

    if [[ -z "$VERSION" ]]; then
        error "No version provided."
    fi
fi

# Ensure version format
if [[ "$VERSION" =~ ^v[0-9]+ ]]; then
    TAG_NAME="$VERSION"
    RAW_VERSION="${VERSION#v}"
else
    TAG_NAME="v$VERSION"
    RAW_VERSION="$VERSION"
fi

ZIP_NAME="iSimulator.zip"
VERSIONED_ZIP_NAME="iSimulator-${RAW_VERSION}.zip"

info "Preparing release for iSimulator ${TAG_NAME}..."

# Check prerequisites
info "Checking prerequisites..."
command -v xcodebuild >/dev/null 2>&1 || error "xcodebuild tool is required but not installed."
command -v ditto >/dev/null 2>&1 || error "ditto tool is required but not installed."

if [[ "$DRY_RUN" == false ]]; then
    command -v gh >/dev/null 2>&1 || error "GitHub CLI (gh) is required to publish releases. Install with: brew install gh"
    if ! gh auth status >/dev/null 2>&1; then
        error "GitHub CLI is not authenticated. Run 'gh auth login' to authenticate."
    fi

    # Step 1: Update project version, commit, push, and tag before building
    info "Updating Xcode MARKETING_VERSION to ${RAW_VERSION}..."
    sed -i '' "s/MARKETING_VERSION = [^;]*;/MARKETING_VERSION = ${RAW_VERSION};/g" "$PBXPROJ_PATH"

    if ! git diff --quiet -- "$PBXPROJ_PATH"; then
        git add "$PBXPROJ_PATH"
        git commit --only "$PBXPROJ_PATH" -m "Bump version to ${RAW_VERSION}"
        success "Committed version update (${RAW_VERSION})."
    else
        info "Xcode project MARKETING_VERSION is already ${RAW_VERSION}."
    fi

    info "Pushing commit to remote origin..."
    git push origin HEAD

    if [[ "$SKIP_TAG" == false ]]; then
        LOCAL_TAG_EXISTS=false
        REMOTE_TAG_EXISTS=false

        if git rev-parse -q --verify "refs/tags/$TAG_NAME" >/dev/null 2>&1; then
            LOCAL_TAG_EXISTS=true
        fi
        if git ls-remote --tags --refs origin "refs/tags/$TAG_NAME" 2>/dev/null | grep -q "refs/tags/$TAG_NAME"; then
            REMOTE_TAG_EXISTS=true
        fi

        if [[ "$LOCAL_TAG_EXISTS" == true || "$REMOTE_TAG_EXISTS" == true ]]; then
            if [[ "$OVERRIDE_TAG" == false && -t 0 ]]; then
                read -r -p "Git tag ${TAG_NAME} already exists. Override it? [y/N]: " OVERRIDE_CONFIRM
                if [[ "$OVERRIDE_CONFIRM" =~ ^[Yy]$ ]]; then
                    OVERRIDE_TAG=true
                fi
            fi

            if [[ "$OVERRIDE_TAG" == true ]]; then
                info "Overriding Git tag ${TAG_NAME}..."
                git tag -fa "$TAG_NAME" -m "Release ${TAG_NAME}"
                git push --force origin "refs/tags/$TAG_NAME"
                success "Overrode and pushed Git tag ${TAG_NAME}."
            else
                warn "Git tag ${TAG_NAME} already exists and override was not selected. Keeping existing tag."
                if [[ "$REMOTE_TAG_EXISTS" == false ]]; then
                    info "Pushing local Git tag ${TAG_NAME} to remote origin..."
                    git push origin "refs/tags/$TAG_NAME"
                fi
            fi
        else
            info "Creating Git tag ${TAG_NAME}..."
            git tag -a "$TAG_NAME" -m "Release ${TAG_NAME}"
            info "Pushing Git tag ${TAG_NAME} to remote origin..."
            git push origin "refs/tags/$TAG_NAME"
            success "Created and pushed Git tag ${TAG_NAME}."
        fi
    fi
fi

# Step 2: Clean & Build Release App
info "Building iSimulator in Release configuration..."
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

xcodebuild -project "$REPO_ROOT/iSimulator.xcodeproj" \
    -scheme "iSimulator" \
    -configuration "Release" \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    clean build \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    > "$BUILD_DIR/build.log" 2>&1 || {
        cat "$BUILD_DIR/build.log"
        error "xcodebuild failed. Check build logs above."
    }

APP_PATH="$BUILD_DIR/DerivedData/Build/Products/Release/iSimulator.app"

if [[ ! -d "$APP_PATH" ]]; then
    error "Built app not found at path: $APP_PATH"
fi

success "Successfully built iSimulator.app"

# Step 3: Code Sign, Notarize & Package
NOTARY_KEYCHAIN_PROFILE="${NOTARY_KEYCHAIN_PROFILE:-${NOTARYTOOL_PROFILE:-${KEYCHAIN_PROFILE:-}}}"

has_notary_credentials() {
    [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]] && return 0
    [[ -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER_ID:-}" && ( -n "${NOTARY_KEY_PATH:-}" || -n "${NOTARY_KEY_BASE64:-}" ) ]] && return 0
    [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]] && return 0
    return 1
}

if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -n 1 || true)
    if [[ -n "$SIGN_IDENTITY" ]]; then
        info "Auto-detected Developer ID identity: $SIGN_IDENTITY"
    fi
fi

if [[ -n "$SIGN_IDENTITY" ]] && ! has_notary_credentials; then
    for candidate in iSimulatorNotary ScreenMirror notarytool AC_PASSWORD; do
        if xcrun notarytool history --keychain-profile "${candidate}" >/dev/null 2>&1; then
            NOTARY_KEYCHAIN_PROFILE="${candidate}"
            info "Using notarytool keychain profile '${candidate}'."
            break
        fi
    done
fi

if [[ "$NOTARIZE" == false && -n "$SIGN_IDENTITY" ]] && has_notary_credentials; then
    NOTARIZE=true
fi

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
    info "Signing application with Developer ID: $SIGN_IDENTITY..."
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_PATH"
    codesign --verify --deep --strict --verbose=2 "$APP_PATH"
    success "Successfully signed iSimulator.app"
    if [[ "$NOTARIZE" == false ]]; then
        warn "Developer ID signed, but notarization credentials were not provided. Set NOTARY_KEYCHAIN_PROFILE (or NOTARY_KEY_ID / APPLE_ID) to notarize."
    fi
else
    if [[ "$NOTARIZE" == true ]]; then
        error "Notarization requires a Developer ID Application signing identity (--sign-identity or DEVELOPER_ID_APPLICATION)."
    fi
    info "Signing application (ad-hoc)..."
    codesign --force --deep --sign - "$APP_PATH" || warn "Ad-hoc code signing failed, proceeding anyway."
fi

if [[ "$NOTARIZE" == true ]]; then
    info "Notarizing iSimulator.app..."
    NOTARY_ZIP="$BUILD_DIR/iSimulator-notarize.zip"
    TEMP_KEY_FILE=""

    cleanup_notary() {
        rm -f "$NOTARY_ZIP"
        if [[ -n "$TEMP_KEY_FILE" && -f "$TEMP_KEY_FILE" ]]; then
            rm -f "$TEMP_KEY_FILE"
        fi
    }
    trap cleanup_notary EXIT

    ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$NOTARY_ZIP"

    NOTARY_ARGS=("submit" "$NOTARY_ZIP" "--wait")
    if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
        NOTARY_ARGS+=("--keychain-profile" "$NOTARY_KEYCHAIN_PROFILE")
    elif [[ -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER_ID:-}" && ( -n "${NOTARY_KEY_PATH:-}" || -n "${NOTARY_KEY_BASE64:-}" ) ]]; then
        KEY_FILE="${NOTARY_KEY_PATH:-}"
        if [[ -z "$KEY_FILE" && -n "${NOTARY_KEY_BASE64:-}" ]]; then
            TEMP_KEY_FILE="$BUILD_DIR/AuthKey_${NOTARY_KEY_ID}.p8"
            echo "$NOTARY_KEY_BASE64" | base64 --decode > "$TEMP_KEY_FILE"
            KEY_FILE="$TEMP_KEY_FILE"
        fi
        NOTARY_ARGS+=("--key" "$KEY_FILE" "--key-id" "$NOTARY_KEY_ID" "--issuer" "$NOTARY_ISSUER_ID")
    elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
        NOTARY_ARGS+=("--apple-id" "$APPLE_ID" "--team-id" "$APPLE_TEAM_ID" "--password" "$APPLE_APP_PASSWORD")
    else
        error "Notarization requested, but no notarization credentials were provided."
    fi

    xcrun notarytool "${NOTARY_ARGS[@]}"
    success "Notarization succeeded!"

    info "Stapling notarization ticket to iSimulator.app..."
    xcrun stapler staple "$APP_PATH"
    xcrun stapler validate "$APP_PATH"
    spctl --assess --type execute --verbose "$APP_PATH"
    success "Stapled and verified iSimulator.app"

    cleanup_notary
    trap - EXIT
fi

info "Creating zip archives..."
cd "$BUILD_DIR/DerivedData/Build/Products/Release"
ditto -c -k --sequesterRsrc --keepParent "iSimulator.app" "$BUILD_DIR/$ZIP_NAME"
cp "$BUILD_DIR/$ZIP_NAME" "$BUILD_DIR/$VERSIONED_ZIP_NAME"
cd "$REPO_ROOT"

success "Package archives created: $ZIP_NAME and $VERSIONED_ZIP_NAME"

if [[ "$DRY_RUN" == true ]]; then
    warn "Dry-run mode active. Skipping git commit, tag, and GitHub release step."
    info "Generated files in temporary build location:"
    ls -lh "$BUILD_DIR/$ZIP_NAME" "$BUILD_DIR/$VERSIONED_ZIP_NAME"
    success "Dry run complete!"
    exit 0
fi

# Step 4: Create GitHub Release
info "Publishing release to GitHub..."

GH_FLAGS=()
if [[ "$IS_DRAFT" == true ]]; then
    GH_FLAGS+=("--draft")
fi
if [[ "$IS_PRERELEASE" == true ]]; then
    GH_FLAGS+=("--prerelease")
fi
if [[ -n "$RELEASE_NOTES" ]]; then
    GH_FLAGS+=("--notes" "$RELEASE_NOTES")
elif [[ -n "$RELEASE_NOTES_FILE" ]]; then
    GH_FLAGS+=("--notes-file" "$RELEASE_NOTES_FILE")
else
    GH_FLAGS+=("--generate-notes")
fi

if gh release view "$TAG_NAME" >/dev/null 2>&1; then
    if [[ "$OVERRIDE_TAG" == true ]]; then
        info "Existing GitHub release $TAG_NAME found. Deleting to recreate..."
        gh release delete "$TAG_NAME" --yes
        gh release create "$TAG_NAME" \
            "$BUILD_DIR/$ZIP_NAME" \
            "$BUILD_DIR/$VERSIONED_ZIP_NAME" \
            --title "$TAG_NAME" \
            "${GH_FLAGS[@]}"
    else
        info "Existing GitHub release $TAG_NAME found. Uploading updated assets..."
        gh release upload "$TAG_NAME" \
            "$BUILD_DIR/$ZIP_NAME" \
            "$BUILD_DIR/$VERSIONED_ZIP_NAME" \
            --clobber
    fi
else
    gh release create "$TAG_NAME" \
        "$BUILD_DIR/$ZIP_NAME" \
        "$BUILD_DIR/$VERSIONED_ZIP_NAME" \
        --title "$TAG_NAME" \
        "${GH_FLAGS[@]}"
fi

success "Release $TAG_NAME published successfully to GitHub!"
