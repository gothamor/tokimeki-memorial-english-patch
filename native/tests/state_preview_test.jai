// The Memory Album reads a state from the real writer without restoring it.
// Synthetic pixels and RAM only. No disc, window, or player saves needed.
//   jai native/tests/state_preview_test.jai && native/tests/state_preview_test

#load "../src/common.jai";

main :: () {
    failures := 0;
    expect :: (ok: bool, what: string) #expand {
        if !ok { failures += 1; print("FAIL: %\n", what); }
    }

    game := Game_Dll.{code_hash = "preview-test"};
    runtime.game = *game;
    runtime.memcards.saves_dir = tprint("%/../.build/test/preview", #filepath);
    runtime.ram = NewArray(2 * 1024 * 1024, u8);
    runtime.scratch = NewArray(1024, u8);
    gpu_init();
    screen_init();
    f := *runtime.screen.latest;
    f.w = 2; f.h = 2;
    f.pixels[0] = 0xFF12_3456;
    f.pixels[1] = 0;
    f.pixels[FRAME_MAX_W] = 0xFFAA_BBCC;
    f.pixels[FRAME_MAX_W + 1] = 0xFF00_FF00;

    runtime.tk.r[31] = 0x8004382c;
    game_settings.state_slot = STATE_SLOTS;
    path := state_path(STATE_SLOTS);
    state_request(.SAVE);
    state_point(*runtime.tk);
    data, ok := read_entire_file(path);
    if !ok { print("FAIL: no state written\n"); exit(1); }
    defer free(data);
    f.pixels[0] = 0;
    runtime.ram[0] = 123;
    preview := state_preview(STATE_SLOTS);
    expected := u8.[0x12, 0x34, 0x56, 255, 0, 0, 0, 255, 0xAA, 0xBB, 0xCC, 255, 0, 255, 0, 255];
    expect(preview.exists && !preview.problem.count && preview.saved_at != 0, "read the saved slot");
    expect(preview.w == 2 && preview.h == 2 && preview.rgba.count == expected.count &&
           memcmp(preview.rgba.data, expected.data, expected.count) == 0, "packed rows, RGBA colours and opaque black");
    expect(!f.pixels[0] && runtime.ram[0] == 123, "preview didn't restore the state");

    // The launcher has no loaded game, only the disc check's expected hash.
    runtime.game = null;
    preview = state_preview_at(STATE_SLOTS, runtime.memcards.saves_dir, "preview-test");
    expect(preview.exists && preview.rgba.count == expected.count, "desktop preview without runtime");
    runtime.game = *game;
    game_settings.state_slot = 2;
    ok, _ = state_resume(0);
    expect(!ok, "refused slot zero");
    ok, _ = state_resume(STATE_SLOTS + 1);
    expect(!ok, "refused slot past the last");
    game.code_hash = "other";
    loaded, problem := state_resume(STATE_SLOTS);
    expect(!loaded && game_settings.state_slot == 2 && runtime.ram[0] == 123, "failed resume leaves state alone");
    preview = state_preview(STATE_SLOTS);
    expect(preview.exists && preview.problem.count && !preview.rgba.count, "refused a different build");
    game.code_hash = "preview-test";
    runtime.tk.r[31] = 0;
    loaded, problem = state_resume(STATE_SLOTS);
    expect(loaded && game_settings.state_slot == STATE_SLOTS && runtime.tk.r[31] == 0x8004382c &&
           runtime.ram[0] == 0 && f.pixels[0] == 0xFF12_3456, "resume at saved frame and return address");
    expect(write_entire_file(path, slice(data, 0, data.count - 1)), "wrote a truncated frame");
    preview = state_preview(STATE_SLOTS);
    expect(preview.exists && preview.problem == "Damaged" && !preview.rgba.count, "refused a truncated picture");
    // The first section's size is an unsigned 64-bit count after its 16-byte name.
    memset(data.data + size_of(State_Header) + 16, 0xFF, 8);
    expect(write_entire_file(path, data), "wrote a bad section size");
    preview = state_preview(STATE_SLOTS);
    expect(preview.problem == "Damaged" && !preview.rgba.count, "refused an overflowing section");
    file_delete(path);
    preview = state_preview(STATE_SLOTS);
    expect(!preview.exists && !preview.problem.count && !preview.rgba.count, "empty slot");

    if failures  exit(1);
    print("State preview tests passed\n");
}
