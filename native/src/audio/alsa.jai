// Sound output on Linux through ALSA (libasound, opened with dlopen, so a
// system without it plays silently instead of failing to start). The
// "default" device: PipeWire and PulseAudio both provide it, and route it
// to whatever the desktop's output is. 44.1 kHz 16-bit stereo, about 40 ms
// of device buffer (as WASAPI's), ALSA's own plug converting to the
// device's format and rate. A render thread waits on the device and copies
// from the ring (audio_out.jai) with the audio_out context. An underrun is
// recovered in place; a device that goes away (unplugged, the sound server
// restarted) is opened again, as wasapi.jai does.

audio_out_start_from :: (base: #Context) {
    a := *audio_out;
    if a.running  return;
    a.write_pos = 0;
    a.read_pos = 0;
    audio_out_set_context(base);
    if !alsa_load() {
        print("ALSA (libasound.so.2) isn't installed; playing without sound\n");
        a.running = true;   // the ring is still consumed: see audio_out_queue's callers
        a.open = false;
        return;
    }
    a.running = true;
    proc :: (param: *void) -> u32 #c_call {
        push_context audio_out.ctx {
            audio_thread();
        }
        return 0;
    }
    a.thread = CreateThread(null, 0, cast(*void) proc, null, 0, null);
}

// Stops the render thread and closes the device: it wakes at least every
// 200 ms (a second when there's no device), so this can wait that long.
audio_out_stop :: () {
    a := *audio_out;
    if !a.running  return;
    a.running = false;
    if a.thread {
        WaitForSingleObject(a.thread, INFINITE);
        a.thread = null;   // (the shim's thread objects aren't freed, as on macOS)
    }
    a.open = false;
    a.read_pos = a.write_pos;
}

// A short sound played once on a device of its own (the launcher's system
// sounds), from a 16-bit PCM WAV in memory, on a thread that ends with it.
// The WAV must stay alive (they're made once and kept).
alsa_play_wav :: (wav: [] u8) {
    if wav.count < 44 || !alsa_load()  return;
    job := New(Wav_Job);
    job.wav = wav;
    // A detached thread with a small stack: it ends, and is gone, with its sound.
    proc :: (param: *void) -> *void #c_call {
        job := cast(*Wav_Job) param;
        ctx: #Context;
        push_context ctx {
            play_wav(job.wav);
            free(job);
        }
        return null;
    }
    attr: pthread_attr_t;
    pthread_attr_init(*attr);
    pthread_attr_setstacksize(*attr, 512 * 1024);
    pthread_attr_setdetachstate(*attr, 1 /* PTHREAD_CREATE_DETACHED */);
    thread: pthread_t;
    if pthread_create(*thread, *attr, proc, job) != 0  free(job);
    pthread_attr_destroy(*attr);
}

#scope_file

SND_PCM_STREAM_PLAYBACK :: 0;
SND_PCM_FORMAT_S16_LE :: 2;
SND_PCM_ACCESS_RW_INTERLEAVED :: 3;
LATENCY_US :: 40_000;
CHUNK_FRAMES :: 1024;

Alsa :: struct {
    snd_pcm_open:         (pcm: **void, name: *u8, stream: s32, mode: s32) -> s32 #c_call;
    snd_pcm_set_params:   (pcm: *void, format: s32, access: s32, channels: u32, rate: u32, soft_resample: s32, latency_us: u32) -> s32 #c_call;
    snd_pcm_get_params:   (pcm: *void, buffer_size: *u64, period_size: *u64) -> s32 #c_call;
    snd_pcm_writei:       (pcm: *void, buffer: *void, frames: u64) -> s64 #c_call;
    snd_pcm_avail_update: (pcm: *void) -> s64 #c_call;
    snd_pcm_wait:         (pcm: *void, timeout_ms: s32) -> s32 #c_call;
    snd_pcm_recover:      (pcm: *void, err: s32, silent: s32) -> s32 #c_call;
    snd_pcm_drain:        (pcm: *void) -> s32 #c_call;
    snd_pcm_close:        (pcm: *void) -> s32 #c_call;
    snd_strerror:         (err: s32) -> *u8 #c_call;
}
alsa: Alsa;
alsa_state: enum u8 { UNTRIED; LOADED; MISSING; };

alsa_load :: () -> bool {
    if alsa_state == .UNTRIED {
        ok := dl_load(*alsa, "libasound.so.2", "libasound.so");
        alsa_state = ifx ok then .LOADED else .MISSING;
    }
    return alsa_state == .LOADED;
}

alsa_error :: (err: s64) -> string {
    return to_string(alsa.snd_strerror(cast(s32) err));
}

open_pcm :: (channels: u32, rate: u32, latency_us: u32) -> *void, string {
    // TOKI_ALSA_DEVICE: another ALSA device; the tests use ALSA's stock
    // file:'PATH',raw to keep the samples instead of playing them.
    device := "default";
    override := getenv("TOKI_ALSA_DEVICE");
    if override && override[0]  device = to_string(override);
    pcm: *void;
    err := alsa.snd_pcm_open(*pcm, temp_c_string(device), SND_PCM_STREAM_PLAYBACK, 0);
    if err < 0  return null, alsa_error(err);
    err = alsa.snd_pcm_set_params(pcm, SND_PCM_FORMAT_S16_LE, SND_PCM_ACCESS_RW_INTERLEAVED, channels, rate, 1, latency_us);
    if err < 0 {
        alsa.snd_pcm_close(pcm);
        return null, alsa_error(err);
    }
    return pcm, "";
}

audio_thread :: () {
    a := *audio_out;
    buffer: [CHUNK_FRAMES * 2] s16;
    said_missing := false;
    while a.running {
        pcm, problem := open_pcm(2, AUDIO_RATE, LATENCY_US);
        if !pcm {
            // No device (or none usable): drop what the game queues, try again later.
            if !said_missing  print("No sound output (%); trying again every second\n", problem);
            said_missing = true;
            a.read_pos = a.write_pos;
            sleep_milliseconds(1000);
            continue;
        }
        said_missing = false;
        a.primed = false;   // a new device starts from silence
        a.open = true;
        lost := false;
        while a.running && !lost {
            waited := alsa.snd_pcm_wait(pcm, 200);
            if waited < 0 && alsa.snd_pcm_recover(pcm, waited, 1) < 0  break;
            avail := alsa.snd_pcm_avail_update(pcm);
            if avail < 0 {
                if alsa.snd_pcm_recover(pcm, cast(s32) avail, 1) < 0  break;
                continue;
            }
            while avail > 0 && a.running {
                n := min(avail, CHUNK_FRAMES);
                audio_out_fill(buffer.data, n);
                if a.muted  memset(buffer.data, 0, n * 4);
                written := alsa.snd_pcm_writei(pcm, buffer.data, cast(u64) n);
                if written < 0 {
                    // An underrun (EPIPE) or a suspend is recovered; anything
                    // else means the device is gone: open it again.
                    if alsa.snd_pcm_recover(pcm, cast(s32) written, 1) < 0  lost = true;
                    break;
                }
                avail -= written;
            }
            reset_temporary_storage();
        }
        a.open = false;
        alsa.snd_pcm_close(pcm);
    }
}

Wav_Job :: struct { wav: [] u8; }

play_wav :: (wav: [] u8) {
    // RIFF/WAVE: the fmt and data chunks.
    channels, rate, bits: u32;
    data: [] u8;
    at := 12;
    while at + 8 <= wav.count {
        id := string.{4, wav.data + at};
        size := cast(s64) (cast(*u32) (wav.data + at + 4)).*;
        body := wav.data + at + 8;
        if id == "fmt " && size >= 16 {
            channels = (cast(*u16) (body + 2)).*;
            rate = (cast(*u32) (body + 4)).*;
            bits = (cast(*u16) (body + 14)).*;
        } else if id == "data" {
            data.data = body;
            data.count = min(size, wav.count - (at + 8));
        }
        at += 8 + size + (size & 1);
    }
    if bits != 16 || !channels || !rate || !data.count  return;
    pcm := open_pcm(channels, rate, 100_000);
    if !pcm  return;
    frames := data.count / (2 * channels);
    done: s64;
    while done < frames {
        written := alsa.snd_pcm_writei(pcm, data.data + done * 2 * channels, cast(u64) (frames - done));
        if written < 0 {
            if alsa.snd_pcm_recover(pcm, cast(s32) written, 1) < 0  break;
            continue;
        }
        done += written;
    }
    alsa.snd_pcm_drain(pcm);
    alsa.snd_pcm_close(pcm);
}
