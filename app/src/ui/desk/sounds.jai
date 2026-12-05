// The system's sounds: a chime when ときめき OS starts, a ding for an
// error or a notice, paper crumpling when the Trash is emptied, a falling
// chime at Shut Down. They're made here (no files), as 16-bit WAVs in
// memory, and played by Windows' PlaySound (winmm), AppKit's NSSound or a
// short ALSA stream of their own, so the Music Player's own audio output is
// never touched. Off in the Control Panel (Sounds),
// and never while the game runs. The start chime has its own switch there,
// off by default.

System_Sound :: enum u8 { START; ERROR; NOTICE; EMPTY_TRASH; SHUT_DOWN; }
SOUND_NAMES :: string.["Start", "Error", "Notice", "Empty Trash", "Shut Down"];

sound_wavs: [5] [..] u8;   // made once; PlaySound reads them while they play

#if OS == .WINDOWS {
    winmm :: #library,system "winmm";
    PlaySoundW :: (sound: *void, module: *void, flags: u32) -> s32 #foreign winmm;
    SND_ASYNC     :: 0x0001;
    SND_NODEFAULT :: 0x0002;
    SND_MEMORY    :: 0x0004;

    play_system_sound :: (sound: System_Sound, force := false) {
        if !force && (!files.display.sounds || nat.play)  return;
        wav := *sound_wavs[cast(s64) sound];
        if !wav.count  make_sound(wav, sound);
        PlaySoundW(wav.data, null, SND_MEMORY | SND_ASYNC | SND_NODEFAULT);
    }
} else #if OS == .LINUX {
    // Linux: through ALSA (native/src/audio/alsa.jai), on a short-lived
    // stream of its own, so the Music Player's output is never touched.
    play_system_sound :: (sound: System_Sound, force := false) {
        if !force && (!files.display.sounds || nat.play)  return;
        wav := *sound_wavs[cast(s64) sound];
        if !wav.count  make_sound(wav, sound);
        alsa_play_wav(wav.*);
    }
} else {
    // macOS: an NSSound made once from the WAV (AppKit plays it on its own).
    ns_sounds: [5] *void;

    play_system_sound :: (sound: System_Sound, force := false) {
        if !force && (!files.display.sounds || nat.play)  return;
        i := cast(s64) sound;
        if !ns_sounds[i] {
            wav := *sound_wavs[i];
            if !wav.count  make_sound(wav, sound);
            data := objc_msg(objc_class("NSData"), "dataWithBytes:length:", *void, wav.data, cast(u64) wav.count);
            ns_sounds[i] = objc_msg(objc_msg(objc_class("NSSound"), "alloc", *void), "initWithData:", *void, data);
            if !ns_sounds[i]  return;
        }
        objc_send(ns_sounds[i], "stop");
        objc_send(ns_sounds[i], "play");
    }
}

#scope_file

RATE :: 22050;

make_sound :: (wav: *[..] u8, sound: System_Sound) {
    samples: [..] float;
    samples.allocator = temp;
    // A soft bell: a sine with an octave over it, fading.
    bell :: (samples: *[..] float, at: float, freq: float, length: float, level: float) {
        start := cast(s64) (at * RATE);
        n := cast(s64) (length * RATE);
        while samples.count < start + n  array_add(samples, 0);
        for i: 0..n - 1 {
            t := cast(float) i / RATE;
            attack := min(1.0, t / 0.005);
            env := attack * exp(-t * 4.5 / length);
            v := sin(TAU * freq * t) + 0.35 * sin(TAU * freq * 2 * t) + 0.12 * sin(TAU * freq * 3 * t);
            samples.*[start + i] += v * env * level;
        }
    }
    if sound == {
      case .START;
        // A rising heart-shaped arpeggio: C, E, G, C, then a soft chord.
        bell(*samples, 0.00, 523.25, 0.9, 0.22);
        bell(*samples, 0.13, 659.25, 0.9, 0.2);
        bell(*samples, 0.26, 783.99, 0.9, 0.2);
        bell(*samples, 0.39, 1046.5, 1.4, 0.2);
        bell(*samples, 0.39, 659.25, 1.4, 0.12);
      case .ERROR;
        bell(*samples, 0.0, 440, 0.45, 0.3);
        bell(*samples, 0.0, 466.16, 0.45, 0.2);   // a little sour
      case .NOTICE;
        bell(*samples, 0.0, 880, 0.6, 0.28);
      case .EMPTY_TRASH;
        // Paper crumpling: bursts of noise, falling.
        seed: u32 = 12345;
        n := cast(s64) (0.55 * RATE);
        for i: 0..n - 1 {
            seed = seed * 1664525 + 1013904223;
            noise := (cast(float) (seed >> 8) / cast(float) (1 << 24)) * 2 - 1;
            t := cast(float) i / RATE;
            crackle := ifx (seed >> 3) % 9 == 0 then 1.0 else 0.25;
            env := exp(-t * 4) * (0.6 + 0.4 * sin(t * 90));
            array_add(*samples, noise * crackle * env * 0.35);
        }
      case .SHUT_DOWN;
        bell(*samples, 0.00, 1046.5, 0.8, 0.2);
        bell(*samples, 0.15, 783.99, 0.8, 0.2);
        bell(*samples, 0.30, 659.25, 0.8, 0.2);
        bell(*samples, 0.45, 523.25, 1.3, 0.22);
    }
    // The WAV: RIFF header, then 16-bit mono samples.
    data_bytes := samples.count * 2;
    put32 :: (wav: *[..] u8, v: u32) { for k: 0..3  array_add(wav, cast(u8) ((v >> (8 * k)) & 0xFF)); }
    put16 :: (wav: *[..] u8, v: u16) { array_add(wav, cast(u8) (v & 0xFF)); array_add(wav, cast(u8) (v >> 8)); }
    tag :: (wav: *[..] u8, s: string) { for k: 0..3  array_add(wav, s[k]); }
    tag(wav, "RIFF"); put32(wav, cast(u32) (36 + data_bytes)); tag(wav, "WAVE");
    tag(wav, "fmt "); put32(wav, 16); put16(wav, 1); put16(wav, 1);
    put32(wav, RATE); put32(wav, RATE * 2); put16(wav, 2); put16(wav, 16);
    tag(wav, "data"); put32(wav, cast(u32) data_bytes);
    for samples {
        v := cast(s16) (clamp(it, -1, 1) * 32000);
        put16(wav, cast,no_check(u16) v);
    }
}
