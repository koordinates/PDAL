#!/bin/bash
set -eu

# Runs in an amd64 container, and cross-compiles when TARGET_ARCH=arm64.
DEB_VER=$1
JOBS=${KX_BUILD_JOBS:-8}
export DEBIAN_FRONTEND=noninteractive

# kx-proposed carries PGDG builds of GDAL, PROJ and GEOS that are newer than ours
# but come without matching -dev packages. Build against the kx and Debian ones.
cat > /etc/apt/preferences.d/kx-proposed-last <<'PREF'
Package: *
Pin: release l=kx-proposed trixie
Pin-Priority: 100
PREF

PACKAGES=(ccache cmake file gdal-data)
LIB_ARCH=
CMAKE_ARGS=(
    -DCMAKE_C_COMPILER_LAUNCHER=ccache
    -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
)

if [ "${TARGET_ARCH-}" = arm64 ]; then
    TRIPLET=aarch64-linux-gnu
    LIB_ARCH=:arm64
    dpkg --add-architecture arm64
    # The repo's amd64 and arm64 libc6 have different changelogs, and dpkg won't
    # install both unless it skips them.
    echo 'path-exclude=/usr/share/doc/*' > /etc/dpkg/dpkg.cfg.d/no-docs

    # libgdal-dev:arm64 depends on libexprtk-dev, which apt won't accept from
    # another architecture as it's "Architecture: all". PDAL doesn't use it, so
    # satisfy that with an empty package.
    mkdir -p /tmp/exprtk-stub/DEBIAN
    cat > /tmp/exprtk-stub/DEBIAN/control <<'CONTROL'
Package: libexprtk-dev-arm64-stub
Version: 1
Architecture: arm64
Maintainer: Koordinates CI Builder <support@koordinates.com>
Provides: libexprtk-dev
Description: Empty package to satisfy libgdal-dev:arm64
CONTROL
    dpkg-deb --build /tmp/exprtk-stub /tmp/exprtk-stub.deb
    PACKAGES+=(crossbuild-essential-arm64 /tmp/exprtk-stub.deb)

    # For the dpkg-shlibdeps that cpack runs.
    export DEB_HOST_ARCH=arm64

    CMAKE_ARGS+=(
        -DCMAKE_SYSTEM_NAME=Linux
        -DCMAKE_SYSTEM_PROCESSOR=aarch64
        "-DCMAKE_C_COMPILER=${TRIPLET}-gcc"
        "-DCMAKE_CXX_COMPILER=${TRIPLET}-g++"
        "-DPKG_CONFIG_EXECUTABLE=/usr/bin/${TRIPLET}-pkg-config"
        # CMake only defaults to the Debian multiarch directory for native builds.
        "-DCMAKE_INSTALL_LIBDIR=lib/${TRIPLET}"
        -DCPACK_DEBIAN_PACKAGE_ARCHITECTURE=arm64
        -DDIMBUILDER_EXECUTABLE=/mnt/build/native/dimbuilder
    )
fi

apt-get update -y
apt-get install -y --no-install-recommends \
    "${PACKAGES[@]}" \
    "libcurl4-openssl-dev${LIB_ARCH}" \
    "libgeotiff-dev${LIB_ARCH}" \
    "libgdal-dev${LIB_ARCH}" \
    "gdal-plugins${LIB_ARCH}"

cd /mnt/build

if [ "${TARGET_ARCH-}" = arm64 ]; then
    # The build runs dimbuilder to generate a header, so it needs an amd64 one.
    echo "--- Building a native dimbuilder..."
    cmake -S /src/dimbuilder -B native \
        -DCMAKE_BUILD_TYPE=Release \
        -DNLOHMANN_INCLUDE_DIR=/src/vendor/nlohmann \
        -DUTFCPP_INCLUDE_DIR=/src/vendor/utfcpp/source
    cmake --build native --parallel "${JOBS}"
    test -x native/dimbuilder
fi

# configure
echo "+++ Configuring..."
cmake -S /src -B . \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_PLUGIN_PGPOINTCLOUD=OFF \
    -DWITH_TESTS=NO \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCPACK_DEBIAN_PACKAGE_MAINTAINER=craig.destigter@koordinates.com \
    -DCPACK_DEBIAN_PACKAGE_SHLIBDEPS=ON \
    -DCPACK_DEBIAN_PACKAGE_GENERATE_SHLIBS=ON \
    -DCPACK_DEBIAN_PACKAGE_GENERATE_SHLIBS_POLICY=">=" \
    -DCPACK_DEBIAN_FILE_NAME=DEB-DEFAULT \
    "${CMAKE_ARGS[@]}"

# compile
echo "--- Compiling..."
cmake --build . --verbose --parallel "${JOBS}"
ccache --show-stats

# compile
echo "--- Testing..."
ctest --output-on-failure

# build deb
echo "+++ Packaging..."
cpack -G DEB -R "${DEB_VER}"

cp -v pdal_*.deb /builds/
