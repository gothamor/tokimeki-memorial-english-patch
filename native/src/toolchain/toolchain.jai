// The build tools: clang and lld, from a pinned llvm-mingw release.
//
// Only the seven files the build needs are fetched (about 52 MB instead of
// the 191 MB archive): their compressed bytes are read straight out of the
// release zip with HTTP range requests, at the offsets pinned below, then
// inflated and checked against pinned SHA-256 hashes. Everything goes to
// %LOCALAPPDATA%\TokimekiNative\toolchain\<release>\. The generated C is
// freestanding, so no headers or libraries are needed.
//
// To move to a newer release: read the zip's central directory (an HTTP
// range request on its last few MB), then update the URL and the table
// (local header offset, compressed and uncompressed size, CRC32, SHA-256).

TOOLCHAIN_RELEASE :: "llvm-mingw-20261117-ucrt-x86_64";
TOOLCHAIN_URL     :: "https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/llvm-mingw-20261117-ucrt-x86_64.zip";

Toolchain_File :: struct {
    name:        string;
    offset:      s64;    // of the local file header in the zip
    packed:      s64;    // compressed size
    size:        s64;
    crc:         u32;
    sha256:      string;
}

TOOLCHAIN_FILES :: Toolchain_File.[
    .{"clang-23.exe",        181363575,    41156,    95744, 0x7e92b91c, "27e11abf7afa4b079ac842ce3a2a0a017fe0dfbacf3d00a807abce2dc392f51a"},
    .{"ld.lld.exe",          113296754,  2024288,  5184512, 0x41cbb10e, "045cc96609596ae92674b5dbdea7daa04fcda6f8d84f6049364424c7c1b80210"},
    .{"libclang-cpp.dll",    115450290, 17756534, 49638400, 0xcba87aa3, "a00ceeb7a795d306fd6eacd8c66d20f82fed69a1fe1a4ae94c4321a87c14f0d4"},
    .{"libLLVM-23.dll",      133360067, 31191133, 77681152, 0x58572aa3, "e275abbffdec097a8e2d390ee5092db9110122ed64f685cc043fd0de997e9bfb"},
    .{"libc++.dll",          179453617,   645376,  1997824, 0x3d398192, "d284515521a5e52bd5f86a4705f86340848c8ab8b0618cbf5df83a02d89b1589"},
    .{"libunwind.dll",       184019884,    71058,   183808, 0x5e1e2899, "3475aabb06b363cc03fbb425d23e7ff1fd19e07a2db32b452affb778ce34da39"},
    .{"libwinpthread-1.dll", 176827928,   115543,   320000, 0x2c619924, "c5e6eaaf0f1bf495d890fd0711510aba7ca9b779d5ff62aa537e6b2ddaf05a0a"},
];

toolchain_dir :: () -> string {
    return native_path(.LOCAL, tprint("toolchain\\%", TOOLCHAIN_RELEASE));
}

// The installed toolchain, if every file is there with its pinned size.
// (Hashes are checked when the files are installed.)
installed_toolchain :: () -> Toolchain, ok: bool {
    dir := toolchain_dir();
    for TOOLCHAIN_FILES {
        kind, size := os_path_kind(path_combine(dir, it.name));
        if kind != .FILE || size != it.size  return .{}, false;
    }
    return .{clang = copy_string(path_combine(dir, "clang-23.exe")), lld_link = copy_string(path_combine(dir, "ld.lld.exe")), lld_flavor_link = true}, true;
}

// How much is still to download (0 if the tools are installed).
toolchain_download_size :: () -> s64 {
    dir := toolchain_dir();
    total: s64 = 0;
    for TOOLCHAIN_FILES {
        kind, size := os_path_kind(path_combine(dir, it.name));
        if kind != .FILE || size != it.size  total += it.packed;
    }
    return total;
}

// Download and check the missing files. `report` is told what happens;
// `progress` (optional, read by another thread) gets the bytes, and its
// cancel stops the download.
#if OS == .WINDOWS {
    install_toolchain :: (report: (message: string) = null, progress: *Build_Progress = null) -> Toolchain, ok: bool, error: string {
        dir := toolchain_dir();
        if !make_directory_if_it_does_not_exist(dir, recursive = true)  return .{}, false, tprint("Couldn't create %", dir);
        if progress { progress.bytes_total = toolchain_download_size(); progress.bytes_done = 0; }
        Download :: struct { progress: *Build_Progress; before: s64; packed: s64; }
        for f: TOOLCHAIN_FILES {
            path := path_combine(dir, f.name);
            kind, size := os_path_kind(path);
            if kind == .FILE && size == f.size  continue;
            if progress && progress.cancel  return .{}, false, "Cancelled";
            if report  report(tprint("Downloading % (% MB)...", f.name, (f.packed + 524287) / 1048576));
            margin := 1024;   // the local header's name and extra field
            raw := NewArray(30 + margin + f.packed, u8);
            defer array_free(raw);
            d := Download.{progress, ifx progress then progress.bytes_done else 0, f.packed};
            got, problem := http_get(TOOLCHAIN_URL, raw, f.offset, raw.count, (done: s64, data: *void) -> bool {
                d := cast(*Download) data;
                if !d.progress  return true;
                d.progress.bytes_done = d.before + min(done, d.packed);
                return !d.progress.cancel;
            }, *d);
            if progress  progress.bytes_done = d.before + f.packed;
            if progress && progress.cancel  return .{}, false, "Cancelled";
            if problem  return .{}, false, problem;
            if got < 30 || (cast(*u32) raw.data).* != 0x0403_4B50  return .{}, false, tprint("% isn't where it should be in the release", f.name);
            name_len  := cast(s64) (cast(*u16) (raw.data + 26)).*;
            extra_len := cast(s64) (cast(*u16) (raw.data + 28)).*;
            method    := (cast(*u16) (raw.data + 8)).*;
            start := 30 + name_len + extra_len;
            if method != 8 || start + f.packed > got  return .{}, false, tprint("% has an unexpected layout in the release", f.name);
            data := NewArray(f.size, u8);
            defer array_free(data);
            inflate_problem := inflate(array_view(raw, start, f.packed), data);
            if inflate_problem  return .{}, false, tprint("Couldn't unpack %: %", f.name, inflate_problem);
            if crc32_update(0, data.data, data.count) != f.crc || sha256_hex(data.data, data.count) != f.sha256
                return .{}, false, tprint("% didn't match its checksum; nothing was installed", f.name);
            part := tprint("%.part", path);
            if !write_entire_file(part, data.data, data.count) || !os_move_replace(part, path)
                return .{}, false, tprint("Couldn't write %", path);
        }
        tc, ok := installed_toolchain();
        if !ok  return tc, false, "The build tools are incomplete after installing";
        return tc, true, "";
    }
} else #if OS == .LINUX {
    // Linux builds with the system's clang (recompile.jai, find_toolchain):
    // nothing to download. Without it, the error names the command that
    // installs it on this distro (from /etc/os-release); the app never
    // runs a package manager or sudo itself. SteamOS and the immutable
    // distros (Fedora Silverblue, Bazzite) can't install packages this way
    // and aren't supported yet (docs/native-port.md "Building the game on
    // Linux").
    install_toolchain :: (report: (message: string) = null, progress: *Build_Progress = null) -> Toolchain, ok: bool, error: string {
        tc, found := find_toolchain();
        if found  return tc, true, "";
        return .{}, false, tprint("The game is built with clang, which isn't installed. Install it with:\n    %\nthen try again.", clang_install_command());
    }

    // The command that installs clang here, from /etc/os-release's ID and
    // ID_LIKE.
    clang_install_command :: () -> string {
        text, ok := read_entire_file("/etc/os-release",, temp);
        ids: [..] string;
        ids.allocator = temp;
        if ok  for line: split(text, "\n",, temp) {
            if !begins_with(line, "ID=") && !begins_with(line, "ID_LIKE=")  continue;
            value := trim(slice(line, find_index_from_left(line, #char "=") + 1, line.count), "\" '");
            for split(value, " ",, temp)  if it.count  array_add(*ids, it);
        }
        for ids {
            if it == "debian" || it == "ubuntu" || it == "linuxmint" || it == "pop" || it == "elementary"  return "sudo apt install clang";
            if it == "fedora" || it == "rhel" || it == "centos"  return "sudo dnf install clang";
            if it == "arch" || it == "manjaro" || it == "endeavouros"  return "sudo pacman -S clang";
            if it == "opensuse" || it == "suse" || begins_with(it, "opensuse")  return "sudo zypper install clang";
            if it == "gentoo"  return "sudo emerge sys-devel/clang";
            if it == "void"  return "sudo xbps-install clang";
            if it == "alpine"  return "sudo apk add clang";
            if it == "nixos"  return "nix-shell -p clang (or add clang to your configuration)";
        }
        return "your distribution's package manager (the package is usually called clang)";
    }
} else {
    // macOS builds with Xcode's Command Line Tools (recompile.jai,
    // find_toolchain): nothing to download. Without them, ask macOS to
    // install them (its own dialog, a few minutes), then try again.
    install_toolchain :: (report: (message: string) = null, progress: *Build_Progress = null) -> Toolchain, ok: bool, error: string {
        tc, found := find_toolchain();
        if found  return tc, true, "";
        run_tool(string.["/usr/bin/xcode-select", "--install"]);
        return .{}, false, "The game is built with Apple's Command Line Tools, which aren't on this Mac yet. macOS is offering to install them: choose Install in its window, wait until it's done, then try again.";
    }
}
