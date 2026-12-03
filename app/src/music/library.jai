// The launcher's music library: the game's soundtrack, pulled off the
// player's disc by music/extract.jai and played by music/player.jai in the
// desktop's Music Player (ui/desk_music.jai). A launcher feature only: the
// Python patcher, the bundle and the patched output never see it.
//
//   %LOCALAPPDATA%\TokimekiPatcher\Music\
//     seq\NAME.SEQ|VH|VB   the sequenced music (VAB_SEQ), as on the disc
//     xa\BGM378.xa         the streamed music file, raw 2352-byte sectors
//     cdda\track02.pcm     Track 2 (CD audio), 44.1 kHz stereo
//     reverb.bin           the game's reverb preset (from its EXE)
//     music.ini            what's there; written last
//
// docs/native-app.md "Music player", docs/game-internals.md "Music".

MUSIC_FORMAT :: 2;   // music.ini's `format`: a library of another format is extracted again

Music_Kind :: enum u8 { SEQ; XA; CD; }

Music_Track :: struct {
    kind:      Music_Kind;
    title:     string;      // heap
    group:     string;      // a constant: the list's heading
    // SEQ: the container and the sequence in it, with the game's volume for it.
    seq_name:  string;      // heap: "SPRING"
    seq_index: s64;
    seq_vol:   s64;         // the container's byte for it (not the volume the game uses: seq.jai)
    // XA: the stream (file and channel) and its sectors in BGM378.xa.
    // CD: its sectors in track02.pcm.
    xa_file, xa_chan: u8;
    first, last: s64;
    coding:    u8;
    seconds:   float;       // XA and CD: the length; SEQ: 0 (it loops)
}

Music_Library :: struct {
    folder:    string;      // heap: ...\Music, "" when nothing can be kept (the screenshot harness)
    loaded:    bool;        // music.ini read (or found missing)
    ok:        bool;        // a current library is there
    tracks:    [..] Music_Track;
    reverb:    [0x44] u8;   // SpuSetReverbModeParam's block for the game's mode
    reverb_work: u32;       // the mode's work area, in 8-byte units
}

music_dir_override: string;   // --music (development): another folder

music_folder :: () -> string {
    if music_dir_override.count  return music_dir_override;
    if !app.settings_path.count  return "";
    local := app_folder(.LOCAL);
    if !local.count  return "";
    return path_combine(path_combine(local, "TokimekiPatcher"), "Music");
}

// The file a track is played from ("" if none).
music_track_file :: (index: s64) -> string {
    lib := *music.lib;
    if !lib.folder.count || index < 0 || index >= lib.tracks.count  return "";
    t := *lib.tracks[index];
    if t.kind == {
      case .SEQ; return path_combine(path_combine(lib.folder, "seq"), tprint("%.SEQ", t.seq_name));
      case .XA;  return path_combine(path_combine(lib.folder, "xa"), "BGM378.xa");
      case .CD;  return path_combine(path_combine(lib.folder, "cdda"), "track02.pcm");
    }
    return "";
}

music_library_free :: (lib: *Music_Library) {
    for lib.tracks { free(it.title); free(it.seq_name); }
    array_reset(*lib.tracks);
    lib.ok = false;
}

// Reads music.ini (on the UI thread: a small local file, once).
music_library_load :: (lib: *Music_Library) {
    music_library_free(lib);
    lib.loaded = true;
    free(lib.folder);
    lib.folder = copy_string(music_folder());
    if !lib.folder.count  return;
    text, ok := read_entire_file(path_combine(lib.folder, "music.ini"), log_errors = false);
    if !ok  return;
    defer free(text);
    format := -1;
    for line: split(text, "\n",, allocator = temp) {
        l := trim(line);
        eq := find_index_from_left(l, #char "=");
        if eq < 0  continue;
        key := slice(l, 0, eq);
        fields := split(slice(l, eq + 1, l.count - eq - 1), ",",, allocator = temp);
        number :: (i: s64) -> s64 #expand { if i >= fields.count  return 0; v := string_to_int(trim(fields[i])); return v; }
        if key == {
          case "format";      format = number(0);
          case "reverb_work"; lib.reverb_work = cast(u32) number(0);
          case "seq";
            // seq=NAME,slot,volume: one sequence of a container
            if fields.count < 3  continue;
            t: Music_Track;
            t.kind = .SEQ;
            t.seq_name = copy_string(trim(fields[0]));
            t.seq_index = number(1);
            t.seq_vol = number(2);
            t.group = seq_group(t.seq_name);
            array_add(*lib.tracks, t);
          case "xa";
            // xa=file,chan,first,last,coding
            if fields.count < 5  continue;
            t: Music_Track;
            t.kind = .XA;
            t.xa_file = cast(u8) number(0);
            t.xa_chan = cast(u8) number(1);
            t.first = number(2);
            t.last = number(3);
            t.coding = cast(u8) number(4);
            t.seconds = xa_seconds(t.first, t.last, t.coding);
            title, group, hidden := xa_title(t.xa_file, t.xa_chan);
            if hidden  continue;
            t.title = copy_string(title);
            t.group = group;
            array_add(*lib.tracks, t);
          case "cd";
            // cd=first,last (2352-byte sectors of track02.pcm)
            if fields.count < 2  continue;
            t: Music_Track;
            t.kind = .CD;
            t.first = number(0);
            t.last = number(1);
            t.seconds = cast(float) (t.last - t.first + 1) / 75.0;
            n := 0;
            for lib.tracks  if it.kind == .CD  n += 1;
            t.title = copy_string(tprint("CD audio %", n + 1));
            t.group = "CD audio";
            array_add(*lib.tracks, t);
        }
    }
    reverb, reverb_ok := read_entire_file(path_combine(lib.folder, "reverb.bin"), log_errors = false);
    if reverb_ok && reverb.count == 0x44  memcpy(lib.reverb.data, reverb.data, 0x44);
    free(reverb);
    // Titles: "Spring 2" needs the container's count.
    for * t: lib.tracks  if t.kind == .SEQ {
        count := 0;
        for lib.tracks  if it.kind == .SEQ && it.seq_name == t.seq_name  count += 1;
        t.title = copy_string(seq_title(t.seq_name, t.seq_index, count));
    }
    lib.ok = format == MUSIC_FORMAT && lib.tracks.count > 0;
    if !lib.ok  { for lib.tracks { free(it.title); free(it.seq_name); } array_reset(*lib.tracks); }
    else  quick_sort(lib.tracks, track_order);
}

// The list's order: the groups as MUSIC_GROUPS lists them, then the title.
track_order :: (a: Music_Track, b: Music_Track) -> s64 {
    ga, gb := group_rank(a.group), group_rank(b.group);
    if ga != gb  return ga - gb;
    if a.kind == .SEQ && b.kind == .SEQ && a.seq_name == b.seq_name  return a.seq_index - b.seq_index;
    return compare_nocase(a.title, b.title);
}

group_rank :: (group: string) -> s64 {
    for MUSIC_GROUPS  if it == group  return it_index;
    return MUSIC_GROUPS.count;
}

// XA: one sector of 18 sound groups every 8 sectors of the file (the
// stream is interleaved with 7 others), at 37.8 or 18.9 kHz.
xa_seconds :: (first: s64, last: s64, coding: u8) -> float {
    sectors := (last - first) / 8 + 1;
    per_sector := ifx coding & 1 then 2016.0 else 4032.0;   // samples per side
    rate := ifx coding & 4 then 18900.0 else 37800.0;
    return cast(float) (sectors * per_sector / rate);
}

format_time :: (seconds: float) -> string {
    s := cast(s64) max(seconds, 0);
    return tprint("%:%", s / 60, formatInt(s % 60, minimum_digits = 2));
}

// Development: TokimekiPatcher.exe --music extract <disc> <dir>
//                                  --music list <dir>
//                                  --music render <dir> <piece> <out.wav> [seconds]
// The same code as the Music Player, without a window.
music_dev_mode :: (args: [] string) -> s32 {
    if args.count < 4 { print("usage: --music extract <disc> <dir> | list <dir> | render <dir> <piece> <out.wav> [seconds]\n"); return 2; }
    what := args[2];
    if what == "extract" {
        if args.count < 5  return 2;
        music_dir_override = copy_string(path_absolute(args[4]));
        bundle, ok, error := load_bundle();
        if !ok { print("bundle: %\n", error); return 1; }
        started := seconds_since_init();
        t := start_music_extract(args[3], *bundle);
        while !task_finished(t)  sleep_milliseconds(50);
        if !t.ok { print("Failed: %\n", t.error); return 1; }
        print("Extracted to % in % s\n", t.folder, seconds_since_init() - started);
        return 0;
    }
    music_dir_override = copy_string(path_absolute(args[3]));
    music_init();
    music_library_load(*music.lib);
    if !music.lib.ok { print("No library in %\n", music_dir_override); return 1; }
    if what == "list" {
        for music.lib.tracks {
            if it.kind == .SEQ  print("% [%] % (% %, vol %)\n", it_index, it.group, it.title, it.seq_name, it.seq_index, it.seq_vol);
            else print("% [%] % (% s, sectors %-%)\n", it_index, it.group, it.title, it.seconds, it.first, it.last);
        }
        return 0;
    }
    if what == "render" && args.count >= 6 {
        seconds := ifx args.count >= 7 then cast(float) string_to_float(args[6]) else 60.0;
        music.repeat = false;   // once through (a looping song still fades after two loops)
        problem := music_render_to_wav(string_to_int(args[4]), args[5], seconds);
        if problem { print("%\n", problem); return 1; }
        print("Saved %\n", args[5]);
        return 0;
    }
    return 2;
}
