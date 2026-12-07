# Linux builds run in our Debian/Ubuntu images on the docker agents, macOS builds directly on the
# Mac agents.

registry = "registry.session.codes/"

events = ["push", "pull_request", "tag", "deployment", "cron", "manual"]

apt_get = "apt-get -o=Dpkg::Use-Pty=0 -q"

default_cmake = {
    "CMAKE_BUILD_TYPE": "Release",
    "CMAKE_CXX_FLAGS": "-fdiagnostics-color=always",
    "CMAKE_CXX_COMPILER_LAUNCHER": "ccache",
}

run_tests = ["./tests/tests --use-colour yes"]

def cmake_args(opts):
    args = []
    for k, v in opts.items():
        if type(v) == "bool":
            v = "ON" if v else "OFF"
        elif " " in v:
            v = '"%s"' % v
        args.append("-D%s=%s" % (k, v))
    return " ".join(args)

def workflow(name, labels, step):
    return {
        "name": name,
        "labels": labels,
        "when": [{"event": events}],
        "steps": [dict(step, name = "build")],
    }

# The build step, without its image: the commands, run from the top of the checkout, run the given
# setup commands, configure and build in build/, and then run the given test commands.
def build_step(setup, cmake, test):
    return {
        "environment": {"CLICOLOR_FORCE": "1"},  # Lets color through ninja (1.9+)
        "commands": ['echo "Building on $${CI_MACHINE}"'] + setup + [
            "mkdir build",
            "cd build",
            "cmake .. -G Ninja " + cmake_args(dict(default_cmake, **cmake)),
            "ninja -v",
        ] + test,
    }

def linux(name, image, arch = "amd64", deps = ["g++"], setup = [], cmake = {}, test = run_tests):
    step = build_step(
        [
            'echo "man-db man-db/auto-update boolean false" | debconf-set-selections',
            apt_get + " update",
            apt_get + " install -y eatmydata",
            "eatmydata " + apt_get + " dist-upgrade -y",
            "eatmydata " + apt_get + " install --no-install-recommends -y " +
            " ".join(["cmake", "git", "ninja-build", "pkg-config", "ccache"] + deps),
        ] + setup,
        cmake,
        test,
    )
    return workflow(
        name,
        {"platform": "linux/" + arch, "backend": "docker"},
        dict(step, image = registry + image, pull = True),
    )

def clang(version):
    return linux(
        "Debian sid: clang-%d (amd64)" % version,
        "debian-sid-clang",
        deps = ["clang-%d" % version],
        cmake = {"CMAKE_C_COMPILER": "clang-%d" % version, "CMAKE_CXX_COMPILER": "clang++-%d" % version},
    )

def full_llvm(version):
    cmake = {
        "CMAKE_C_COMPILER": "clang-%d" % version,
        "CMAKE_CXX_COMPILER": "clang++-%d" % version,
        "CMAKE_CXX_FLAGS": "-fdiagnostics-color=always -stdlib=libc++",
    }
    for kind in ["EXE", "MODULE", "SHARED", "STATIC"]:
        cmake["CMAKE_%s_LINKER_FLAGS" % kind] = "-fuse-ld=lld-%d" % version
    return linux(
        "Debian sid: llvm-%d (amd64)" % version,
        "debian-sid-clang",
        deps = [
            "clang-%d" % version,
            "lld-%d" % version,
            "libc++-%d-dev" % version,
            "libc++abi-%d-dev" % version,
        ],
        cmake = cmake,
    )

def macos(name, arch, cmake = {}):
    return workflow(
        name,
        {"platform": "darwin/" + arch, "backend": "local"},
        dict(build_step([], cmake, run_tests), image = "sh"),
    )

def main(ctx):
    lint = workflow("lint check", {"platform": "linux/amd64", "backend": "docker"}, {
        "image": registry + "lint",
        "pull": True,
        "commands": [
            'echo "Building on $${CI_MACHINE}"',
            apt_get + " update",
            apt_get + " install -y eatmydata",
            "eatmydata " + apt_get + " install --no-install-recommends -y git clang-format-19",
            "./utils/ci/lint-check.sh",
        ],
    })

    return [
        lint,
        linux("Debian sid (amd64)", "debian-sid"),
        linux("Debian sid: Debug (amd64)", "debian-sid", cmake = {"CMAKE_BUILD_TYPE": "Debug"}),
        clang(17),
        full_llvm(17),
        clang(19),
        full_llvm(19),
        linux("Debian bullseye (amd64)", "debian-bullseye"),
        linux("Debian stable (i386)", "debian-stable/i386"),

        # ARM builds; armhf builds in a 32-bit image on the arm64 agents.
        linux("Debian sid (ARM64)", "debian-sid", arch = "arm64"),
        linux(
            "Debian stable (armhf)",
            "debian-stable/arm32v7",
            arch = "arm64",
            cmake = {"CMAKE_CXX_FLAGS": "-fdiagnostics-color=always -Wno-error=maybe-uninitialized"},
        ),
        linux("Debian bullseye (armhf)", "debian-bullseye/arm32v7", arch = "arm64"),

        linux("Ubuntu noble (amd64)", "ubuntu-noble"),
        linux("Ubuntu jammy (amd64)", "ubuntu-jammy"),
        linux(
            "Ubuntu focal (amd64)",
            "ubuntu-focal",
            deps = ["g++-10"],
            cmake = {"CMAKE_C_COMPILER": "gcc-10", "CMAKE_CXX_COMPILER": "g++-10"},
        ),

        macos("macOS (Release, Intel)", "amd64"),
        macos("macOS (Debug, Intel)", "amd64", cmake = {"CMAKE_BUILD_TYPE": "Debug"}),
        macos("macOS (Release, ARM)", "arm64"),
        macos("macOS (Debug, ARM)", "arm64", cmake = {"CMAKE_BUILD_TYPE": "Debug"}),

        # Cross-compiled with mingw, with the tests run under wine.
        linux(
            "Windows (amd64)",
            "debian-win32-cross",
            deps = ["build-essential", "g++-mingw-w64-x86-64-posix", "wine64"],
            setup = [
                "update-alternatives --set x86_64-w64-mingw32-gcc /usr/bin/x86_64-w64-mingw32-gcc-posix",
                "update-alternatives --set x86_64-w64-mingw32-g++ /usr/bin/x86_64-w64-mingw32-g++-posix",
            ],
            cmake = {
                "CMAKE_CXX_COMPILER": "/usr/bin/x86_64-w64-mingw32-g++-posix",
                "CMAKE_SYSTEM_NAME": "Windows",
            },
            test = [
                'export WINEPATH="$$(dirname $$(/usr/bin/x86_64-w64-mingw32-g++-posix -print-libgcc-file-name));/usr/x86_64-w64-mingw32/lib"',
                "WINEDEBUG=-all wine-stable ./tests/tests.exe --use-colour yes",
            ],
        ),
    ]
