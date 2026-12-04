configuration := env("BILIKIT_CONFIGURATION", "Debug")
derived_data := justfile_directory() / ".tmp/DerivedData"
app := derived_data / "Build/Products" / configuration / "BiliKit.app"
bundle_id := "com.shiinayane.BiliKit.dev"
installed_app := home_directory() / "Applications/BiliKit Dev.app"

default:
    @just --list

# 构建并 ad-hoc 签名 BiliKit Dev。
build:
    #!/bin/sh
    set -eu
    mkdir -p {{ quote(derived_data) }}
    entitlements={{ quote(derived_data / "BiliKitDev.entitlements") }}
    draft=$(mktemp {{ quote(derived_data / "dev-entitlements.XXXXXX") }})
    trap 'rm -f "$draft"' EXIT
    trap 'exit 1' HUP INT TERM
    # 保留沙盒、网络和文件权限；开发版用传统钥匙串，并且不启动 Sparkle。
    /usr/bin/plutil -remove keychain-access-groups -o "$draft" BiliKitMac/BiliKitMac.entitlements
    /usr/bin/plutil -remove 'com\.apple\.security\.temporary-exception\.mach-lookup\.global-name' "$draft"
    if ! cmp -s "$draft" "$entitlements"; then mv "$draft" "$entitlements"; fi
    # 由 Xcode 在复制嵌套框架后统一签名，避免封存已剥离的构建文件。
    xcrun xcodebuild -project BiliKitMac.xcodeproj -scheme BiliKitMac \
        -configuration {{ quote(configuration) }} -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath {{ quote(derived_data) }} -onlyUsePackageVersionsFromResolvedFile \
        BILIKIT_CHANNEL=Dev BILIKIT_LOCAL_DEVELOPMENT_KEYCHAIN=YES \
        CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
        "CODE_SIGN_ENTITLEMENTS=$entitlements" build
    just _verify-app {{ quote(app) }}

# 启动刚构建的开发版。
run: build
    /usr/bin/open -a {{ quote(app) }}

# 安装到 ~/Applications/BiliKit Dev.app。
install: build
    #!/bin/sh
    set -eu
    target={{ quote(installed_app) }}
    directory=$(dirname "$target")
    mkdir -p "$directory"
    # 同卷暂存目录同时防止两次安装交错替换应用。
    staging="$directory/.bilikit-dev-install"
    if ! mkdir "$staging"; then
        echo "另一次安装仍占用暂存目录：$staging" >&2
        exit 1
    fi
    cleanup() {
        if [ -d "$staging/previous.app" ] && [ ! -e "$target" ]; then
            mv "$staging/previous.app" "$target" || return
        fi
        rm -rf "$staging"
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM
    if [ -L "$target" ] || { [ -e "$target" ] && \
        [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -expect string "$target/Contents/Info.plist")" != {{ quote(bundle_id) }} ]; }; then
        echo "安装位置已有其他应用：$target" >&2
        exit 1
    fi
    /usr/bin/ditto {{ quote(app) }} "$staging/new.app"
    just _verify-app "$staging/new.app"
    if [ -d "$target" ]; then mv "$target" "$staging/previous.app"; fi
    mv "$staging/new.app" "$target"
    printf '%s\n' "$target"

# 运行完整 App Gate。
test:
    sh Scripts/run-quality-gates.sh app

# 运行仓库的静态检查。
check:
    sh Scripts/run-quality-gates.sh static

_verify-app path:
    #!/bin/sh
    set -eu
    app={{ quote(path) }}
    bundle_id={{ quote(bundle_id) }}
    actual=$(/usr/bin/plutil -extract CFBundleIdentifier raw -expect string "$app/Contents/Info.plist")
    if [ "$actual" != "$bundle_id" ]; then
        echo "构建产物的 Bundle ID 不是预期的开发版：$actual" >&2
        exit 1
    fi
    if [ "$(/usr/bin/plutil -extract BiliKitLocalDevelopmentKeychain raw -expect string "$app/Contents/Info.plist")" != YES ]; then
        echo '构建产物未启用开发版钥匙串。' >&2
        exit 1
    fi
    /usr/bin/codesign --verify --deep --strict "$app"
    entitlements=$(/usr/bin/codesign --display --entitlements - --xml "$app" 2>/dev/null)
    if [ "$(printf '%s' "$entitlements" | /usr/bin/plutil -extract 'com\.apple\.security\.app-sandbox' raw -expect bool -)" != true ] || \
        printf '%s' "$entitlements" | /usr/bin/plutil -extract keychain-access-groups raw - >/dev/null 2>&1; then
        echo '开发版签名必须启用沙盒并使用独立的传统钥匙串。' >&2
        exit 1
    fi
