// Sound output on macOS: the default output AudioUnit (it follows the
// system's default device by itself), 44.1 kHz 16-bit interleaved stereo,
// CoreAudio's own converter to the device's format. CoreAudio calls
// render() on its real-time thread; it copies from the ring
// (audio_out.jai) with the audio_out context, never the game's or the
// window's (docs/native-port.md "Shared contexts crash threads").

audio_out_start_from :: (base: #Context) {
    a := *audio_out;
    if a.running  return;
    a.write_pos = 0;
    a.read_pos = 0;
    audio_out_set_context(base);

    desc := AudioComponentDescription.{
        componentType = FOURCC("auou"), componentSubType = FOURCC("def "), componentManufacturer = FOURCC("appl"),
    };
    comp := AudioComponentFindNext(null, *desc);
    unit: *void;
    if !comp || AudioComponentInstanceNew(comp, *unit) != 0 {
        print("No sound output found; playing without sound\n");
        a.running = true;   // the ring is still consumed: see audio_out_queue's callers
        a.open = false;
        return;
    }
    callback := AURenderCallbackStruct.{render, null};
    format := AudioStreamBasicDescription.{
        mSampleRate = AUDIO_RATE, mFormatID = FOURCC("lpcm"), mFormatFlags = 0x4 /* SignedInteger */ | 0x8 /* Packed */,
        mBytesPerPacket = 4, mFramesPerPacket = 1, mBytesPerFrame = 4, mChannelsPerFrame = 2, mBitsPerChannel = 16,
    };
    ok := AudioUnitSetProperty(unit, 23 /* SetRenderCallback */, 1 /* Input scope */, 0, *callback, size_of(AURenderCallbackStruct)) == 0
       && AudioUnitSetProperty(unit, 8 /* StreamFormat */, 1, 0, *format, size_of(AudioStreamBasicDescription)) == 0
       && AudioUnitInitialize(unit) == 0;
    if !ok {
        AudioComponentInstanceDispose(unit);
        print("The sound output couldn't be opened; playing without sound\n");
        a.running = true;
        return;
    }
    a.thread = unit;
    a.primed = false;
    a.running = true;
    a.open = true;
    if AudioOutputUnitStart(unit) != 0  a.open = false;
}

// Stops the output unit (CoreAudio waits for a callback in progress).
audio_out_stop :: () {
    a := *audio_out;
    if !a.running  return;
    a.running = false;
    if a.thread {
        AudioOutputUnitStop(a.thread);
        AudioUnitUninitialize(a.thread);
        AudioComponentInstanceDispose(a.thread);
        a.thread = null;
    }
    a.open = false;
    a.read_pos = a.write_pos;
}

#scope_file

AudioToolbox_ :: #library,system "AudioToolbox";

FOURCC :: (s: string) -> u32 #compile_time {
    return (cast(u32) s[0] << 24) | (cast(u32) s[1] << 16) | (cast(u32) s[2] << 8) | cast(u32) s[3];
}

AudioComponentDescription :: struct {
    componentType:         u32;
    componentSubType:      u32;
    componentManufacturer: u32;
    componentFlags:        u32;
    componentFlagsMask:    u32;
}

AudioStreamBasicDescription :: struct {
    mSampleRate:       float64;
    mFormatID:         u32;
    mFormatFlags:      u32;
    mBytesPerPacket:   u32;
    mFramesPerPacket:  u32;
    mBytesPerFrame:    u32;
    mChannelsPerFrame: u32;
    mBitsPerChannel:   u32;
    mReserved:         u32;
}

AudioBuffer :: struct {
    mNumberChannels: u32;
    mDataByteSize:   u32;
    mData:           *void;
}

AudioBufferList :: struct {
    mNumberBuffers: u32;
    mBuffers:       [1] AudioBuffer;   // variable length
}

Render_Proc :: #type (ref: *void, flags: *u32, timestamp: *void, bus: u32, frames: u32, data: *AudioBufferList) -> s32 #c_call;
AURenderCallbackStruct :: struct {
    inputProc:       Render_Proc;
    inputProcRefCon: *void;
}

AudioComponentFindNext :: (component: *void, desc: *AudioComponentDescription) -> *void #foreign AudioToolbox_;
AudioComponentInstanceNew :: (component: *void, out: **void) -> s32 #foreign AudioToolbox_;
AudioComponentInstanceDispose :: (unit: *void) -> s32 #foreign AudioToolbox_;
AudioUnitSetProperty :: (unit: *void, id: u32, scope: u32, element: u32, data: *void, size: u32) -> s32 #foreign AudioToolbox_;
AudioUnitInitialize :: (unit: *void) -> s32 #foreign AudioToolbox_;
AudioUnitUninitialize :: (unit: *void) -> s32 #foreign AudioToolbox_;
AudioOutputUnitStart :: (unit: *void) -> s32 #foreign AudioToolbox_;
AudioOutputUnitStop :: (unit: *void) -> s32 #foreign AudioToolbox_;

render :: (ref: *void, flags: *u32, timestamp: *void, bus: u32, frames: u32, data: *AudioBufferList) -> s32 #c_call {
    push_context audio_out.ctx {
        if !data || data.mNumberBuffers < 1  return 0;
        buffer := *data.mBuffers[0];
        out := cast(*s16) buffer.mData;
        want := cast(s64) frames;
        if buffer.mDataByteSize < frames * 4  want = buffer.mDataByteSize / 4;
        audio_out_fill(out, want);
        if audio_out.muted  memset(out, 0, want * 4);
        reset_temporary_storage();
    }
    return 0;
}
