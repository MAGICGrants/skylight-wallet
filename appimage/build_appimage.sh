#!/bin/bash
# AppImage Build Script for Skylight Wallet
#
# Usage: ./build_appimage.sh --version <version>
#
# This script builds a Linux AppImage: the AppImage runtime with a squashfs
# image of the app appended. It runs in the builder image (Dockerfile.builder),
# which builds the runtime from source at a pinned commit and provides
# mksquashfs; APPIMAGE_RUNTIME names the runtime.

set -e

# Parse command line arguments
VERSION=""
while [[ $# -gt 0 ]]; do
    case $1 in
        -v|--version)
            VERSION="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 --version <version>"
            echo ""
            echo "Arguments:"
            echo "  -v, --version    Version string for the AppImage (required)"
            echo "  -h, --help       Show this help message"
            echo ""
            echo "Example:"
            echo "  $0 --version 1.0.0"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# Check if version is provided
if [ -z "$VERSION" ]; then
    echo "Error: --version is required"
    echo "Usage: $0 --version <version>"
    echo "Example: $0 --version 1.0.0"
    exit 1
fi

# Version without 'v' prefix (for internal use)
VERSION="${VERSION#v}"
# Version for output filename (with 'v' prefix)
FILE_VERSION="v${VERSION}"

echo "Building AppImage version: $FILE_VERSION"

# Get the project root directory (parent of appimage folder)
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

# Check if Flutter build exists
if [ ! -d "build/linux/x64/release/bundle" ]; then
    echo "Error: Flutter Linux build not found."
    echo "Run 'flutter build linux --release' first."
    exit 1
fi

echo "Creating AppImage structure..."
cd appimage
rm -rf AppDir || true
mkdir -p AppDir/usr/bin
mkdir -p AppDir/usr/lib
mkdir -p AppDir/usr/share/icons/hicolor/512x512/apps
mkdir -p AppDir/usr/share/applications

# Copy the Flutter bundle
echo "Copying Flutter bundle..."
cp -r ../build/linux/x64/release/bundle/* AppDir/usr/bin/

# Copy icon
echo "Copying icon..."
cp ../linux/launcher_icon.png AppDir/usr/share/icons/hicolor/512x512/apps/skylight_wallet.png
cp ../linux/launcher_icon.png AppDir/skylight_wallet.png

# Copy desktop file
echo "Creating desktop entry..."
cp skylight_wallet.desktop AppDir/usr/share/applications/
cp skylight_wallet.desktop AppDir/

# Create AppRun
echo "Creating AppRun..."
cat > AppDir/AppRun << 'EOF'
#!/bin/bash
SELF=$(readlink -f "$0")
HERE=${SELF%/*}
export PATH="${HERE}/usr/bin/:${HERE}/usr/sbin/:${HERE}/usr/games/:${HERE}/bin/:${HERE}/sbin/${PATH:+:$PATH}"
export LD_LIBRARY_PATH="${HERE}/usr/lib/:${HERE}/usr/lib/i386-linux-gnu/:${HERE}/usr/lib/x86_64-linux-gnu/:${HERE}/usr/lib32/:${HERE}/usr/lib64/${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export XDG_DATA_DIRS="${HERE}/usr/share/${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
EXEC="${HERE}/usr/bin/skylight_wallet"
exec "${EXEC}" "$@"
EOF

chmod +x AppDir/AppRun

RUNTIME="${APPIMAGE_RUNTIME:-/opt/appimage/runtime-x86_64}"
if [ ! -x "$RUNTIME" ] || ! command -v mksquashfs > /dev/null; then
    echo "Error: needs the AppImage runtime ($RUNTIME) and mksquashfs."
    echo "Build inside the builder image (Dockerfile.builder), or set APPIMAGE_RUNTIME."
    exit 1
fi

# The icon file managers show for the AppImage, as appimagetool made it.
ln -sf usr/share/icons/hicolor/512x512/apps/skylight_wallet.png AppDir/.DirIcon

# Build the AppImage: the runtime, then the app's squashfs image. Fixed times
# and root ownership keep the image independent of the build machine.
echo "Packaging AppImage..."
DESIRED_NAME="skylight-wallet-${FILE_VERSION}-x86_64.AppImage"
rm -f AppDir.squashfs "$DESIRED_NAME"
mksquashfs AppDir AppDir.squashfs -root-owned -noappend -no-xattrs -comp zstd \
    -mkfs-time 0 -all-time 0 -no-progress -quiet
cat "$RUNTIME" AppDir.squashfs > "$DESIRED_NAME"
chmod +x "$DESIRED_NAME"

# Clean up temporary files
echo "Cleaning up..."
rm -rf AppDir AppDir.squashfs

echo ""
echo "✓ AppImage created successfully!"
if [ -f "$DESIRED_NAME" ]; then
    echo "Output: $DESIRED_NAME"
    echo "Run with: ./appimage/$DESIRED_NAME"
else
    echo "Error: AppImage file not found!"
    exit 1
fi
