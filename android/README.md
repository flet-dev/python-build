# Python for Android

Scripts and CI jobs for building Python for Android.

* Can be run on both Linux and macOS.
* Python 3.12 uses the legacy patched cross-build flow.
* Python 3.13+ uses CPython's official `Android/android.py` build flow.
* Creates Python installation with a structure suitable for https://github.com/flet-dev/mobile-forge.

## Usage

To build Python for a specific ABI:

```
./build.sh 3.13.12 arm64-v8a
```

To build all ABIs:

```
./build-all.sh 3.13.12
```

ABI support (all minors): `arm64-v8a`, `x86_64`, `armeabi-v7a`. The exact set
built per minor is driven by `android_abis` in the top-level `manifest.json`.

## Building from source only

`build.sh` links CPython against bzip2, libffi, OpenSSL, SQLite and xz binaries
(and zstd on Python 3.13+) from
[beeware/cpython-android-source-deps](https://github.com/beeware/cpython-android-source-deps)
releases: on 3.13+ CPython's `Android/android.py` downloads them, on 3.12
`build.sh` itself. App stores that build every app from source, such as F-Droid,
don't accept those. `build-from-source.sh` first compiles them from their upstream
source tarballs with beeware's own build scripts, each with its recipe as of its
release tag (such as `sqlite-3.45.3-3`), then runs `build.sh` and
`package-for-dart.sh`. On 3.12 it also compiles a Python for the build machine
first, which the 3.12 cross-build needs.

```
NDK_HOME=/path/to/ndk DEPS_SRC=/path/to/cpython-android-source-deps \
  ./build-from-source.sh 3.14.10 arm64-v8a
```

- `NDK_HOME`: an Android NDK. It stands in for the NDK versions that CPython
  and the deps scripts pin.
- `DEPS_SRC`: a checkout of `beeware/cpython-android-source-deps`, with its
  tags.

It supports Python 3.12 and later, and writes:

- `dist/python-android-dart-<version>-<abi>.tar.gz`: the archive serious_python
  uses (set `SERIOUS_PYTHON_BUILD_DIST` to this `dist` directory).
- `install/android/<abi>/python-<version>/`: headers and `libpython`, to build
  [dart-bridge](https://github.com/flet-dev/dart-bridge) against
  (`android/build.sh` there).
- `build/hostpython-<version>/bin/python`: a Python of the same version for the
  build machine, with pip (set `SERIOUS_PYTHON_HOST_PYTHON` to it).

## Credits

Build process depends on:
* https://github.com/beeware/cpython-android-source-deps

Based on the work from:
* https://github.com/chaquo/chaquopy/tree/master/target
* https://github.com/beeware/Python-Android-support
* https://github.com/beeware/cpython-android-source-deps
* https://github.com/GRRedWings/python3-android
