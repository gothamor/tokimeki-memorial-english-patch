// Linux: the sound output (native/src/audio/alsa.jai) end to end without a
// disc or speakers. A 1 kHz sine is queued through audio_out at the game's
// pace into ALSA's stock file device (TOKI_ALSA_DEVICE=file:'PATH',raw,
// whose null slave takes samples as fast as they come), then the file is
// read back: the tone's frequency, its level, and no gap after the fade-in.
// Also one of the launcher's one-shot WAVs (alsa_play_wav).
//
//   jai native/tests/alsa_test.jai && native/tests/alsa_test

#load "../src/common.jai";
#import "Math";

main :: () {
    #if OS != .LINUX { print("alsa_test is for Linux\n"); exit(0); }
    failures := 0;
    expect :: (ok: bool, what: string) #expand {
        if !ok { failures += 1; print("FAIL: %\n", what); }
        else print("ok: %\n", what);
    }
    dir := tprint("%/alsa_test_%", ifx getenv("TMPDIR") then to_string(getenv("TMPDIR")) else "/tmp", getpid());
    make_directory_if_it_does_not_exist(dir);
    stream_file := tprint("%/stream.raw", dir);
    setenv("TOKI_ALSA_DEVICE", temp_c_string(tprint("file:'%',raw", stream_file)), 1);

    // The stream: a 1 kHz sine at half scale. The file device has no clock
    // (its slave is null): it takes whatever the thread writes at once,
    // silence until there's sound. So once the device is open, the whole
    // tone goes into the ring in one call, and the output is stopped as
    // soon as it has gone through.
    total := RING_FRAMES - 64;
    tone := NewArray(total * 2, s16);
    for k: 0..total - 1 {
        v := cast(s16) (16384 * sin(TAU * 1000 * cast(float64) k / AUDIO_RATE));
        tone[k * 2] = v; tone[k * 2 + 1] = v;
    }
    audio_out_start_from(context);
    expect(audio_out.running, "the output started");
    start := seconds_since_init();
    while !audio_out.open && seconds_since_init() - start < 5  sleep_milliseconds(1);
    expect(audio_out.open, "a device was open");
    audio_out_queue(tone);
    while audio_out_queued() > 0 && seconds_since_init() - start < 5  sleep_milliseconds(1);

    audio_out_stop();

    data, ok := read_entire_file(stream_file);
    expect(ok && data.count > 0, tprint("the device received samples (% bytes)", data.count));
    samples: [] s16;
    samples.data = cast(*s16) data.data;
    samples.count = data.count / 2;
    // Left channel only; skip the 2 ms fade-in.
    left: [..] s16;
    for i: 0..samples.count / 2 - 1  array_add(*left, samples[i * 2]);
    first := 0;
    while first < left.count && left[first] == 0  first += 1;
    last := left.count - 1;
    while last > first && left[last] == 0  last -= 1;
    // Between the fade-in and the fade-out after the ring ran dry.
    body: [] s16 = array_view(left, first + FADE_FRAMES, max(0, last - first - 2 * FADE_FRAMES));
    peak: s32;
    crossings := 0;
    longest_flat := 0; flat := 0;
    for i: 0..body.count - 2 {
        peak = max(peak, abs(cast(s32) body[i]));
        if (body[i] < 0) != (body[i + 1] < 0)  crossings += 1;
        if body[i] == body[i + 1]  { flat += 1; longest_flat = max(longest_flat, flat); } else flat = 0;
    }
    seconds := cast(float64) body.count / AUDIO_RATE;
    hz := ifx seconds > 0 then crossings / (2 * seconds) else 0.0;
    expect(body.count >= total - 4 * FADE_FRAMES, tprint("the whole tone arrived (% of % frames)", body.count, total));
    expect(abs(hz - 1000) < 5, tprint("1 kHz came out as % Hz", formatFloat(hz, trailing_width = 1)));
    expect(peak > 16000 && peak <= 16384, tprint("the level kept (peak %)", peak));
    expect(longest_flat < 4, tprint("no gap or stall in the tone (longest flat run %)", longest_flat));

    // A one-shot WAV: 0.1 s of a 440 Hz sine, mono 22.05 kHz.
    wav_file := tprint("%/wav.raw", dir);
    setenv("TOKI_ALSA_DEVICE", temp_c_string(tprint("file:'%',raw", wav_file)), 1);
    wav: [..] u8;
    put32 :: (w: *[..] u8, v: u32) { for 0..3 array_add(w, cast,trunc(u8) (v >> (it * 8))); }
    put16 :: (w: *[..] u8, v: u16) { array_add(w, cast,trunc(u8) v, cast,trunc(u8) (v >> 8)); }
    n :: 2205;
    for "RIFF" array_add(*wav, it); put32(*wav, 36 + n * 2);
    for "WAVEfmt " array_add(*wav, it); put32(*wav, 16); put16(*wav, 1); put16(*wav, 1);
    put32(*wav, 22050); put32(*wav, 44100); put16(*wav, 2); put16(*wav, 16);
    for "data" array_add(*wav, it); put32(*wav, n * 2);
    for i: 0..n - 1  put16(*wav, cast,no_check(u16) cast(s16) (8000 * sin(TAU * 440 * cast(float64) i / 22050)));
    alsa_play_wav(wav);
    got: string;
    for 1..200 {
        sleep_milliseconds(10);
        got = read_entire_file(wav_file, log_errors = false);
        if got.count >= n * 2  break;
    }
    expect(got.count == n * 2, tprint("the WAV played whole (% of % bytes)", got.count, n * 2));

    file_delete(stream_file); file_delete(wav_file); rmdir(temp_c_string(dir));
    if failures { print("% failure(s)\n", failures); exit(1); }
    print("alsa_test passed\n");
}
