// The Music Player's sound: a feeder thread that keeps the WASAPI ring
// (native/src/audio/wasapi.jai) about 0.15 s ahead from the playing
// track. Not the UI loop, which slows down or stops when the window is
// calm or minimized. The UI sends commands; the thread reports where it is.
//
// Sources: CD audio (track02.pcm, 44.1 kHz already), XA (BGM378.xa's
// sectors for one stream, decoded and resampled by the port's own
// xa_decode_sector / xa_resample) and SEQ (music/seq.jai: a libsnd-style
// sequencer on the port's sound chip, audio/spu.jai). In the launcher's
// process the chip is free: the game runs in its own process (--play).

Music_Command :: enum u8 { NONE; PLAY; PAUSE; RESUME; STOP; SEEK; QUIT; }

FEED_AHEAD :: 6615;           // frames queued ahead (0.15 s)
FEED_CHUNK :: 735;            // frames rendered at a time (one 60 Hz tick)
FADE_SECONDS :: 8.0;          // "Play through": a looping song fades out after its second loop
SCOPE_SIZE :: 512;
WAVE_SIZE :: 16384;           // the visualizations' samples: every frame, mono, 0.37 s (more than FEED_AHEAD + an FFT)

music: struct {
    lib:        Music_Library;
    extract:    *Music_Task;
    extract_said: bool;       // the chat character mentioned the extraction

    // The window (ui/desk_music.jai).
    selected:   s64 = -1;
    scroll:     float;
    grab:       float;
    last_row:   s64 = -1;     // double clicks
    last_click: float;
    visuals:    bool;         // the visualizations in the list's place (music_vis.jai)
    vis_style:  s32;          // which one (VIS_STYLES)
    vis:        Music_Vis;    // their analysis and motion
    mini:       bool;         // the mini player: the display and the deck only

    // Shared with the thread: the UI writes these under `mutex`.
    mutex:      Mutex;
    command:    Music_Command;
    command_track: s64;
    command_seek: float;
    volume:     float = 0.8;  // 0..1 (read by the thread each chunk)
    repeat:     bool = true;  // loop a song forever, as the game does; off: on to the next

    // The thread's, read by the UI (single words: torn reads only show a stale value).
    thread:     Thread;
    started:    bool;
    current:    s64 = -1;     // the track playing (or paused), -1 for none
    paused:     bool;
    position:   float;        // seconds
    loops:      s64;          // SEQ: loops played
    error:      string;       // heap; set by the thread, taken by the UI
    error_ready: bool;
    scope:      [SCOPE_SIZE] s16;   // the last output, mono
    scope_pos:  s64;
    wave:       [WAVE_SIZE] s16;    // every frame queued, mono (wave_pos: the next one's)
    wave_pos:   s64;
}

// --- The UI's side ---

music_init :: () {
    init(*music.mutex);
}

music_send :: (command: Music_Command, track := -1, seek := 0.0) {
    if !music.started {
        if command == .STOP || command == .QUIT || command == .PAUSE  return;
        music.started = true;
        thread_init(*music.thread, music_thread_proc);
        thread_start(*music.thread);
    }
    lock(*music.mutex);
    music.command = command;
    music.command_track = track;
    music.command_seek = seek;
    unlock(*music.mutex);
}

music_play :: (track: s64) {
    if track < 0 || track >= music.lib.tracks.count  return;
    music.selected = track;
    music_send(.PLAY, track);
}

music_toggle_pause :: () {
    if music.current < 0 {
        music_play(ifx music.selected >= 0 then music.selected else 0);
        return;
    }
    music_send(ifx music.paused then Music_Command.RESUME else .PAUSE);
}

music_pause :: () { if music.current >= 0 && !music.paused  music_send(.PAUSE); }
music_stop  :: () { music_send(.STOP); }

music_playing :: () -> bool { return music.current >= 0 && !music.paused; }

// The app is closing: stop the sound and let the thread go.
music_shutdown :: () {
    if music.extract { music.extract.cancel = true; while !task_finished(music.extract)  sleep_milliseconds(5); free_music_task(music.extract); music.extract = null; }
    if !music.started  return;
    music_send(.QUIT);
    while !thread_is_done(*music.thread, 0)  sleep_milliseconds(2);
    thread_deinit(*music.thread);
    music.started = false;
}

// Each frame: the extraction's end, the thread's errors.
music_poll :: () {
    if music.extract && task_finished(music.extract) {
        t := music.extract;
        music.extract = null;
        if t.ok {
            music_library_load(*music.lib);
            n := music.lib.tracks.count;
            if n  nat_say(tprint("I copied the game's music for you: % pieces. Open the Music Player on the desktop to listen ♥", n), important = true);
        } else if !t.cancel {
            desk_message(.ERROR, "Music Player", tprint("Couldn't copy the music from the disc.\n%", t.error));
        }
        free_music_task(t);
        music.extract_said = false;
    }
    if music.error_ready {
        lock(*music.mutex);
        text := music.error;
        music.error = "";
        music.error_ready = false;
        unlock(*music.mutex);
        desk_message(.ERROR, "Music Player", text);
        free(text);
    }
}

// After the launcher patched the disc or built the PC version: copy the
// music, unless it's there already. `disc_path` is what check_disc takes.
music_extract_after :: (disc_path: string) {
    if !music.lib.loaded  music_library_load(*music.lib);
    if music.lib.ok || music.extract || !disc_path.count || !music_folder().count  return;
    music.extract = start_music_extract(disc_path, *app.bundle);
}

// The disc the launcher knows, for the player's own button.
music_known_disc :: () -> string {
    if nat.has_check  return nat.disc_path;
    if app.has_check  return disc_path_of(*app.check);
    return "";
}

// What check_disc takes again for a checked disc: its .cue, else its Track 1.
disc_path_of :: (check: *Disc_Check) -> string {
    return ifx check.disc.cue_path.count then check.disc.cue_path else check.disc.track1_path;
}

// Development: a piece rendered to a WAV file through the same sources.
music_render_to_wav :: (index: s64, path: string, seconds: float) -> string {
    source: Source;
    problem := source_open(*source, index);
    if problem  return problem;
    defer source_close(*source);
    pcm: [..] s16;
    defer array_free(pcm);
    want := cast(s64) (seconds * AUDIO_RATE);
    while pcm.count / 2 < want && !source.done {
        before := pcm.count;
        source_render(*source, *pcm, FEED_CHUNK);
        source.frames += (pcm.count - before) / 2;
        if pcm.count == before  break;
    }
    header: [44] u8;
    put32 :: (o: s64, v: u32) #expand { (cast(*u32) (header.data + o)).* = v; }
    put16 :: (o: s64, v: u16) #expand { (cast(*u16) (header.data + o)).* = v; }
    bytes := pcm.count * 2;
    memcpy(header.data, "RIFF".data, 4); put32(4, cast(u32) (36 + bytes));
    memcpy(header.data + 8, "WAVEfmt ".data, 8); put32(16, 16); put16(20, 1); put16(22, 2);
    put32(24, AUDIO_RATE); put32(28, AUDIO_RATE * 4); put16(32, 4); put16(34, 16);
    memcpy(header.data + 36, "data".data, 4); put32(40, cast(u32) bytes);
    file, ok := file_open(path, for_writing = true);
    if !ok  return tprint("Couldn't write %.", path);
    file_write(*file, header.data, 44);
    file_write(*file, pcm.data, bytes);
    file_close(*file);
    return "";
}

// The screenshot harness: the scope and the visualizations' samples as
// if `index` were playing at `seconds` (rendered here; nothing is heard).
music_prime_wave :: (index: s64, seconds: float) {
    source: Source;
    if source_open(*source, index)  return;
    defer source_close(*source);
    if source.track.kind != .SEQ  source_seek(*source, seconds);
    pcm: [..] s16;
    defer array_free(pcm);
    volume := music.volume;
    music.volume = 1;
    defer music.volume = volume;
    want := ifx source.track.kind == .SEQ then cast(s64) (seconds * AUDIO_RATE) else WAVE_SIZE;
    rendered := 0;
    while rendered < want && !source.done {
        array_reset_keeping_memory(*pcm);
        source_render(*source, *pcm, FEED_CHUNK);
        if !pcm.count  break;
        frames := pcm.count / 2;
        for f: 0..frames - 1 {
            mono := cast(s16) ((cast(s32) pcm[f * 2] + pcm[f * 2 + 1]) / 2);
            music.wave[(music.wave_pos + f) % WAVE_SIZE] = mono;
            if f % 4 == 0 { music.scope[music.scope_pos % SCOPE_SIZE] = mono; music.scope_pos += 1; }
        }
        music.wave_pos += frames;
        source.frames += frames;
        rendered += frames;
    }
}

// --- The thread ---

#scope_file

Source :: struct {
    index:     s64;
    track:     Music_Track;   // a copy (its strings are the library's)
    file:      OS_File;
    open:      bool;
    sector:    s64;           // the next one to read (CD: of track02.pcm; XA: of BGM378.xa)
    fifo:      [..] s16;      // decoded, not yet queued
    fifo_pos:  s64;
    decoder:   Xa_Decoder;
    resampler: Xa_Resampler;
    seq:       *Seq_Player;
    frames:    s64;           // frames output so far
    fade_from: s64 = -1;      // the frame the fade-out started at
    done:      bool;
}

music_thread_proc :: (thread: *Thread) -> s64 {
    source: Source;
    out: [..] s16;
    audio_on := false;
    while true {
        lock(*music.mutex);
        command := music.command;
        track := music.command_track;
        seek := music.command_seek;
        music.command = .NONE;
        unlock(*music.mutex);

        if command == {
          case .PLAY;
            source_close(*source);
            problem := source_open(*source, track);
            if problem {
                report(problem);
                music.current = -1;
            } else {
                music.current = track;
                music.paused = false;
                music.position = 0;
                music.loops = 0;
                if !audio_on { audio_out_start_from(context); audio_on = true; }
            }
          case .PAUSE;  music.paused = true;
          case .RESUME; music.paused = false;
          case .SEEK;   if source.open  source_seek(*source, seek);
          case .STOP; #through;
          case .QUIT;
            source_close(*source);
            music.current = -1;
            music.paused = false;
            music.position = 0;
            if audio_on { audio_out_stop(); audio_on = false; }
            if command == .QUIT  break;
        }

        if source.open && !music.paused {
            while audio_out_queued() < FEED_AHEAD {
                array_reset_keeping_memory(*out);
                source_render(*source, *out, FEED_CHUNK);
                if out.count  queue(*source, out);
                if source.done {
                    // On to the next piece (Repeat: the same one again), or stop at the end of the list.
                    next := ifx music.repeat then source.index else source.index + 1;
                    source_close(*source);
                    if next < music.lib.tracks.count && !source_open(*source, next) {
                        music.current = next;
                        music.selected = next;
                        music.loops = 0;
                    } else {
                        music.current = -1;
                        break;
                    }
                }
                if !out.count  break;
            }
        }
        sleep_milliseconds(5);
        reset_temporary_storage();
    }
    array_free(out);
    return 0;
}

report :: (problem: string) {
    lock(*music.mutex);
    free(music.error);
    music.error = copy_string(problem);
    music.error_ready = true;
    unlock(*music.mutex);
}

// Volume, fade, the scope, then out.
queue :: (s: *Source, out: [..] s16) {
    v := music.volume;
    gain := v * v;   // closer to how loud it sounds
    frames := out.count / 2;
    for f: 0..frames - 1 {
        g := gain;
        if s.fade_from >= 0 {
            t := cast(float) (s.frames + f - s.fade_from) / (FADE_SECONDS * AUDIO_RATE);
            g *= max(0.0, 1.0 - t);
        }
        l := cast(float) out[f * 2] * g;
        r := cast(float) out[f * 2 + 1] * g;
        out[f * 2] = cast(s16) clamp(l, -32768, 32767);
        out[f * 2 + 1] = cast(s16) clamp(r, -32768, 32767);
        mono := cast(s16) ((cast(s32) out[f * 2] + out[f * 2 + 1]) / 2);
        music.wave[(music.wave_pos + f) % WAVE_SIZE] = mono;
        if f % 4 == 0 {
            music.scope[music.scope_pos % SCOPE_SIZE] = mono;
            music.scope_pos += 1;
        }
    }
    music.wave_pos += frames;
    audio_out_queue(out);
    s.frames += frames;
    if s.fade_from >= 0 && s.frames - s.fade_from >= cast(s64) (FADE_SECONDS * AUDIO_RATE)  s.done = true;
    music.position = cast(float) s.frames / AUDIO_RATE;
}

source_open :: (s: *Source, index: s64) -> string {
    s.* = .{};
    lib := *music.lib;
    if index < 0 || index >= lib.tracks.count  return "There's no such piece.";
    s.index = index;
    s.track = lib.tracks[index];
    t := *s.track;
    if t.kind == {
      case .CD;
        path := path_combine(path_combine(lib.folder, "cdda"), "track02.pcm");
        f, ok := os_open_read(path, sequential = true);
        if !ok  return tprint("Couldn't open %: %", path, os_error_string());
        s.file = f;
        s.sector = t.first;
      case .XA;
        path := path_combine(path_combine(lib.folder, "xa"), "BGM378.xa");
        f, ok := os_open_read(path, sequential = true);
        if !ok  return tprint("Couldn't open %: %", path, os_error_string());
        s.file = f;
        s.sector = t.first;
      case .SEQ;
        seq, problem := seq_open(lib, t);
        if problem  return problem;
        s.seq = seq;
    }
    s.open = true;
    return "";
}

source_close :: (s: *Source) {
    if !s.open  return;
    if s.seq  seq_close(s.seq);
    else      os_close(*s.file);
    array_free(s.fifo);
    s.* = .{};
}

source_seek :: (s: *Source, seconds: float) {
    t := *s.track;
    if t.kind == .SEQ  return;
    seconds = clamp(seconds, 0, max(t.seconds - 0.5, 0));
    if t.kind == .CD {
        s.sector = t.first + cast(s64) (seconds * 75);
    } else {
        per_sector := xa_seconds(0, 0, t.coding);   // one sector's length
        s.sector = t.first + 8 * cast(s64) (seconds / per_sector);
        s.decoder = .{};
        s.resampler = .{};
    }
    array_reset_keeping_memory(*s.fifo);
    s.fifo_pos = 0;
    s.frames = cast(s64) (seconds * AUDIO_RATE);
    music.position = seconds;
}

// `frames` stereo frames (fewer at the end) appended to `out`.
source_render :: (s: *Source, out: *[..] s16, frames: s64) {
    t := *s.track;
    if t.kind == .SEQ {
        looped := seq_render(s.seq, out, frames);
        music.loops = s.seq.loops;
        if looped && !music.repeat && s.seq.loops >= 2 && s.fade_from < 0  s.fade_from = s.frames;
        if s.seq.finished  s.done = true;
        return;
    }
    // Decode until the FIFO holds enough.
    raw: [SECTOR_SIZE] u8;
    while (s.fifo.count - s.fifo_pos) / 2 < frames && s.sector <= t.last {
        if os_read_at(s.file, s.sector * SECTOR_SIZE, raw.data, SECTOR_SIZE) != SECTOR_SIZE { s.sector = t.last + 1; break; }
        if t.kind == .CD {
            pcm: [] s16;
            pcm.data = cast(*s16) raw.data;
            pcm.count = SECTOR_SIZE / 2;
            array_add(*s.fifo, ..pcm);
            s.sector += 1;
        } else {
            if raw[16] == t.xa_file && raw[17] == t.xa_chan {
                samples: [XA_MAX_SAMPLES] s32;
                count, stereo, rate := xa_decode_sector(raw.data, *s.decoder, *samples);
                if count  xa_resample(*s.resampler, samples.data, count, stereo, rate, *s.fifo);
            }
            s.sector += 8;
        }
    }
    n := min(frames, (s.fifo.count - s.fifo_pos) / 2);
    if n > 0  array_add(out, ..array_view(s.fifo, s.fifo_pos, n * 2));
    s.fifo_pos += n * 2;
    if s.fifo_pos > 65536 {
        remaining := s.fifo.count - s.fifo_pos;
        memcpy(s.fifo.data, s.fifo.data + s.fifo_pos, remaining * 2);
        s.fifo.count = remaining;
        s.fifo_pos = 0;
    }
    if n < frames && s.sector > t.last {
        // The end: a looping piece starts over when Repeat is on.
        if music.repeat { s.sector = t.first; s.decoder = .{}; s.resampler = .{}; s.frames = 0; music.loops += 1; }
        else  s.done = true;
    }
}
