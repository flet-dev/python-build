#!/bin/bash
# Builds Python for Android from source only, for app stores that reject prebuilt
# binaries (F-Droid). Same output as `build.sh` + `package-for-dart.sh`, but the
# libraries CPython links against (bzip2, libffi, openssl, sqlite, xz, zstd) are
# compiled here from their upstream source tarballs instead of being downloaded
# prebuilt from beeware/cpython-android-source-deps releases.
#
# Usage: NDK_HOME=<ndk> DEPS_SRC=<checkout> ./build-from-source.sh <python version> <abi>
#
#   NDK_HOME  An Android NDK. It stands in for the NDK versions that CPython and
#             the deps scripts pin.
#   DEPS_SRC  A checkout of https://github.com/beeware/cpython-android-source-deps
#             (its build scripts compile each library).
#
# Supports Python 3.13 and later (CPython's `Android/android.py` flow). Downloads
# only source tarballs, from python.org and each library's own site. The host
# Python's pip comes from the `ensurepip` wheel in CPython's source.
#
# Outputs:
#   dist/python-android-dart-<version>-<abi>.tar.gz
#       the archive serious_python consumes (SERIOUS_PYTHON_BUILD_DIST=<this dir>/dist)
#   install/android/<abi>/python-<version>/
#       headers and libpython, to build dart-bridge against
#   build/hostpython-<version>/bin/python
#       a Python of the same version for this machine, with pip, to package the
#       app's dependencies (SERIOUS_PYTHON_HOST_PYTHON)
set -euo pipefail

script_dir=$(dirname "$(realpath "$0")")
version=${1:?python version, e.g. 3.14.10}
abi=${2:?abi: arm64-v8a, x86_64 or armeabi-v7a}
: "${NDK_HOME:?path to an Android NDK}" "${DEPS_SRC:?path to a cpython-android-source-deps checkout}"
NDK_HOME=$(realpath "$NDK_HOME")
DEPS_SRC=$(realpath "$DEPS_SRC")

read -r version_major version_minor version_micro < <(
    echo "$version" | sed -E 's/^([0-9]+)\.([0-9]+)\.([0-9]+).*/\1 \2 \3/'
)
version_short=$version_major.$version_minor
version_no_pre=$version_major.$version_minor.$version_micro
if [ $((version_major * 100 + version_minor)) -lt 313 ]; then
    echo "build-from-source.sh supports Python 3.13 and later, not $version" >&2
    exit 1
fi

cd "$script_dir"
. abi-to-host.sh

# A private SDK directory whose ndk/<version> entries all point to NDK_HOME, so
# CPython's and the deps' pinned NDK versions resolve to the NDK we were given.
export ANDROID_HOME=$script_dir/build/from-source-sdk
mkdir -p "$ANDROID_HOME/ndk"

# CPython's source, where build.sh looks for it (its `wget -c` then reuses it).
version_dir=$script_dir/build/$version
src_file=$version_dir/Python-$version.tgz
mkdir -p "$version_dir"
wget -c -O "$src_file" "https://www.python.org/ftp/python/$version_no_pre/Python-$version.tgz"

ndk_versions="$(tar -xzOf "$src_file" "Python-$version/Android/android-env.sh" | sed -n 's/^ndk_version=//p' | head -n1)
$(sed -n 's/^ndk_version=//p' "$DEPS_SRC/android-env.sh" | head -n1)"
for ndk_version in $ndk_versions; do
    ln -sfn "$NDK_HOME" "$ANDROID_HOME/ndk/$ndk_version"
done

# The deps this CPython version expects, as `android.py` lists them
# ("<name>-<version>-<build>"), built with beeware's scripts. Their output name
# is what `android.py` would download, so with CACHE_DIR pointing here it uses
# them and downloads nothing.
cache_dir=$script_dir/build/from-source-deps
mkdir -p "$cache_dir"
deps=$(tar -xzOf "$src_file" "Python-$version/Android/android.py" \
    | sed -nE 's/^ *"([a-z0-9]+-[0-9.]+-[0-9]+)",?$/\1/p')
if [ -z "$deps" ]; then
    echo "No dependency list found in Python-$version/Android/android.py" >&2
    exit 1
fi
for name_ver in $deps; do
    name=${name_ver%%-*}
    rest=${name_ver#*-}
    dep_version=${rest%-*}
    dep_build=${rest##*-}
    archive=$name_ver-$HOST.tar.gz
    if [ ! -f "$cache_dir/$archive" ]; then
        (cd "$DEPS_SRC" && ./build.sh "$name" "$dep_version" "$dep_build" "$HOST")
        cp "$DEPS_SRC/$name/build/$dep_version/$HOST/$archive" "$cache_dir/"
    fi
done

CACHE_DIR=$cache_dir ./build.sh "$version" "$abi"

# `android.py make-build` built a Python for this machine first, to cross-compile
# with. A venv of it is the host Python, and package-for-dart.sh uses it to
# compile the stdlib bytecode.
build_python=$script_dir/build/$version/$abi/cross-build/build/python
host_python_dir=$script_dir/build/hostpython-$version
rm -rf "$host_python_dir"
"$build_python" -m venv "$host_python_dir"
"$host_python_dir/bin/python" -m pip --version

bin_dir=$script_dir/build/from-source-bin
mkdir -p "$bin_dir"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$host_python_dir/bin/python" > "$bin_dir/python$version_short"
chmod +x "$bin_dir/python$version_short"
PATH=$bin_dir:$PATH ./package-for-dart.sh install "$version" "$abi"

echo "Python archive:  $script_dir/dist/python-android-dart-$version-$abi.tar.gz"
echo "Python install:  $script_dir/install/android/$abi/python-$version"
echo "Host Python:     $host_python_dir/bin/python"
