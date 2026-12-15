#!/bin/bash
# Builds Python for Android from source only, for builds that can't use prebuilt
# binaries. Same output as `build.sh` + `package-for-dart.sh`, but the
# libraries CPython links against (bzip2, libffi, openssl, sqlite, xz, zstd) are
# compiled here from their upstream source tarballs instead of being downloaded
# prebuilt from beeware/cpython-android-source-deps releases.
#
# Usage: NDK_HOME=<ndk> DEPS_SRC=<checkout> ./build-from-source.sh <python version> <abi>
#
#   NDK_HOME  An Android NDK. It stands in for the NDK versions that CPython and
#             the deps scripts pin.
#   DEPS_SRC  A checkout of https://github.com/beeware/cpython-android-source-deps,
#             with its tags (its build scripts compile each library).
#
# Supports Python 3.12 and later. Downloads only source tarballs, from python.org
# and each library's own site. The host Python's pip comes from the `ensurepip`
# wheel in CPython's source.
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
version_int=$((version_major * 100 + version_minor))
if [ $version_int -lt 312 ]; then
    echo "build-from-source.sh supports Python 3.12 and later, not $version" >&2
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

ndk_versions=$(sed -n 's/^ndk_version=//p' "$DEPS_SRC/android-env.sh" | head -n1)
if [ $version_int -ge 313 ]; then
    ndk_versions+=" $(tar -xzOf "$src_file" "Python-$version/Android/android-env.sh" | sed -n 's/^ndk_version=//p' | head -n1)"
fi
for ndk_version in $ndk_versions; do
    ln -sfn "$NDK_HOME" "$ANDROID_HOME/ndk/$ndk_version"
done

# The deps this CPython version expects ("<name>-<version>-<build>"), built with
# beeware's scripts: for 3.13 and later as `android.py` lists them, for 3.12 as
# build.sh pins them. Their output name is what build.sh or `android.py` would
# download, so with CACHE_DIR pointing here they use them and download nothing.
cache_dir=$script_dir/build/from-source-deps
mkdir -p "$cache_dir"
if [ $version_int -ge 313 ]; then
    deps=$(tar -xzOf "$src_file" "Python-$version/Android/android.py" \
        | sed -nE 's/^ *"([a-z0-9]+-[0-9.]+-[0-9]+)",?$/\1/p')
    if [ -z "$deps" ]; then
        echo "No dependency list found in Python-$version/Android/android.py" >&2
        exit 1
    fi
else
    . ./legacy-deps.sh
    deps=$legacy_deps
fi
# Each library is built with its recipe as of its release tag in DEPS_SRC, such
# as `sqlite-3.45.3-3`, because the recipes' patches follow the newest library
# versions. Without that tag, the checkout's own recipe is used.
recipes_dir=$script_dir/build/from-source-recipes
for name_ver in $deps; do
    name=${name_ver%%-*}
    rest=${name_ver#*-}
    dep_version=${rest%-*}
    dep_build=${rest##*-}
    archive=$name_ver-$HOST.tar.gz
    if [ ! -f "$cache_dir/$archive" ]; then
        if git -C "$DEPS_SRC" rev-parse -q --verify "refs/tags/$name_ver" >/dev/null; then
            recipes=$recipes_dir/$name_ver
            rm -rf "$recipes"
            mkdir -p "$recipes"
            git -C "$DEPS_SRC" archive "$name_ver" | tar -x -C "$recipes"
            ndk_version=$(sed -n 's/^ndk_version=//p' "$recipes/android-env.sh" | head -n1)
            ln -sfn "$NDK_HOME" "$ANDROID_HOME/ndk/$ndk_version"
        else
            echo "No tag $name_ver in $DEPS_SRC, building with its current recipe" >&2
            recipes=$DEPS_SRC
        fi
        (cd "$recipes" && ./build.sh "$name" "$dep_version" "$dep_build" "$HOST")
        cp "$recipes/$name/build/$dep_version/$HOST/$archive" "$cache_dir/"
    fi
done

host_python_dir=$script_dir/build/hostpython-$version
bin_dir=$script_dir/build/from-source-bin
mkdir -p "$bin_dir"

# The host Python is a venv of a Python for this machine, built from the same
# source. package-for-dart.sh finds it as `python3.X` on PATH, and uses it to
# compile the stdlib bytecode.
make_host_python() {
    rm -rf "$host_python_dir"
    "$1" -m venv "$host_python_dir"
    "$host_python_dir/bin/python" -m pip --version
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$host_python_dir/bin/python" > "$bin_dir/python$version_short"
    chmod +x "$bin_dir/python$version_short"
}

if [ $version_int -le 312 ]; then
    # build.sh's 3.12 cross-build runs `python3.12` from PATH
    # (`--with-build-python=yes`), so build it first.
    host_src=$version_dir/host
    host_prefix=$version_dir/host-install
    rm -rf "$host_src" "$host_prefix"
    mkdir -p "$host_src"
    tar -xzf "$src_file" -C "$host_src" --strip-components=1
    (
        cd "$host_src"
        ./configure --prefix="$host_prefix" --without-ensurepip
        make -j "$(getconf _NPROCESSORS_ONLN)"
        make install
    )
    make_host_python "$host_prefix/bin/python$version_short"
    PATH=$bin_dir:$PATH CACHE_DIR=$cache_dir ./build.sh "$version" "$abi"
else
    CACHE_DIR=$cache_dir ./build.sh "$version" "$abi"
    # `android.py make-build` built a Python for this machine first, to
    # cross-compile with.
    make_host_python "$script_dir/build/$version/$abi/cross-build/build/python"
fi

PATH=$bin_dir:$PATH ./package-for-dart.sh install "$version" "$abi"

echo "Python archive:  $script_dir/dist/python-android-dart-$version-$abi.tar.gz"
echo "Python install:  $script_dir/install/android/$abi/python-$version"
echo "Host Python:     $host_python_dir/bin/python"
