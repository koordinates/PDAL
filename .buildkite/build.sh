#!/usr/bin/env bash
set -eux

if which ggrep; then
    # so we can run this locally on MacOS
    # (run `brew install grep` to install this)
    GREP=ggrep
else
    GREP=grep
fi

PDAL_VER="$(${GREP} -Po '(?<=project\(PDAL VERSION )\d+\.\d+\.\d+' CMakeLists.txt)"

IMAGE=$1
OS_SHORTNAME=$2
FULL_IMAGE="${ECR}/${IMAGE}:master.latest"
DEB_BASE_VERSION="${PDAL_VER}"
DEB_VERSION="${DEB_BASE_VERSION}+kx-ci${BUILDKITE_BUILD_NUMBER-0}-$(git show -s --date=format:%Y%m%d --format=git%cd.%h)"
echo "Debian Package Version: ${DEB_VERSION}"

if [ -n "${BUILDKITE_AGENT_ACCESS_TOKEN-}" ]; then
    buildkite-agent meta-data set deb-base-version "$DEB_BASE_VERSION"
    buildkite-agent meta-data set deb-version "$DEB_VERSION"
    echo -e ":debian: Package Version: \`${DEB_VERSION}\`" |
        buildkite-agent annotate --style info --context deb-version
fi

BUILDS_DIR=$(realpath "./build-${OS_SHORTNAME}")
mkdir -p "${BUILDS_DIR}"

SRC_DIR=$(realpath "$(dirname -- "${BASH_SOURCE[0]}")/..")

echo "Building for ${OS_SHORTNAME}/${TARGET_ARCH:-$(uname -m)} ..."
docker pull "${FULL_IMAGE}"
docker run --rm -it \
    -v "${SRC_DIR}:/src" \
    -v "${BUILDS_DIR}:/builds" \
    --tmpfs /tmp:exec \
    ${BUILD_DOCKER_OPTS-} \
    --mount type=volume,target=/mnt/build \
    -v ccache:/ccache \
    -e CCACHE_DIR=/ccache \
    -e TARGET_ARCH \
    -w /src \
    "${FULL_IMAGE}" \
    /src/.buildkite/_compile.sh "${DEB_VERSION}"

echo "✅ debs are in ${BUILDS_DIR} ---"
