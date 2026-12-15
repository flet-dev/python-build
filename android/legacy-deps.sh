# The libraries that build.sh links Python 3.12 and older against on Android, as
# "<name>-<version>-<build>" releases of beeware/cpython-android-source-deps. For a
# given Python version they stay the same, to keep binary compatibility with
# existing wheels. Sourced by build.sh and build-from-source.sh, with version_int
# set, such as 312.
legacy_deps="bzip2-1.0.8-2 libffi-3.4.4-3 sqlite-3.45.3-3 xz-5.4.6-1"
if [ $version_int -le 308 ]; then
    legacy_deps+=" openssl-1.1.1w-3"
else
    legacy_deps+=" openssl-3.0.15-4"
fi
