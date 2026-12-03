// Controllers, written from scratch (docs/native-port.md "P4"). Everything
// becomes the first PlayStation pad's digital buttons (PAD_*), OR-ed
// together: the keyboard (game_window.jai), Xbox pads through XInput, and
// HID gamepads through Raw Input: DualShock 4, DualSense and Switch Pro
// reports parsed here, any other gamepad through hid.dll's report parser.
//
// Buttons are mapped by position, as on a PlayStation pad: the right face
// button is Circle (confirm, the Japanese convention the game uses), the
// bottom one Cross (back), left Square, top Triangle. Sticks also steer
// the D-pad. Only OS DLLs are used (xinput1_4 or xinput9_1_0, hid.dll,
// user32), XInput loaded at run time.

#scope_file
#if OS == .WINDOWS {
user32_input   :: #system_library "user32";
kernel32_input :: #system_library "kernel32";
hid_input      :: #system_library "hid";

RAWINPUTDEVICE :: struct { usage_page: u16; usage: u16; flags: u32; target: HWND; }
RAWINPUTHEADER :: struct { type: u32; size: u32; device: HANDLE; wparam: WPARAM; }
RID_DEVICE_INFO_HID :: struct {
    size: u32; type: u32;
    vendor: u32; product: u32; version: u32;
    usage_page: u16; usage: u16;
    pad: [8] u8;
}
RID_INPUT       :: 0x1000_0003;
RIDI_DEVICENAME :: 0x2000_0007;
RIDI_DEVICEINFO :: 0x2000_000B;
RIDI_PREPARSEDDATA :: 0x2000_0005;
RIM_TYPEHID     :: 2;
RIDEV_DEVNOTIFY :: 0x2000;
RIDEV_REMOVE    :: 0x0001;
GIDC_ARRIVAL    :: 1;
GIDC_REMOVAL    :: 2;

RegisterRawInputDevices :: (devices: *RAWINPUTDEVICE, count: u32, size: u32) -> BOOL #foreign user32_input;
GetRawInputData :: (raw: HANDLE, command: u32, data: *void, size: *u32, header_size: u32) -> u32 #foreign user32_input;
GetRawInputDeviceInfoW :: (device: HANDLE, command: u32, data: *void, size: *u32) -> u32 #foreign user32_input;
LoadLibraryW_ :: (name: *u16) -> HANDLE #foreign kernel32_input "LoadLibraryW";
GetProcAddress_ :: (module: HANDLE, name: *u8) -> *void #foreign kernel32_input "GetProcAddress";
CreateFileW_ :: (name: *u16, access: u32, share: u32, security: *void, creation: u32, flags: u32, template: HANDLE) -> HANDLE #foreign kernel32_input "CreateFileW";
WriteFile_ :: (file: HANDLE, data: *void, size: u32, written: *u32, overlapped: *void) -> BOOL #foreign kernel32_input "WriteFile";
CloseHandle_ :: (handle: HANDLE) -> BOOL #foreign kernel32_input "CloseHandle";

// hid.dll's report parser (generic gamepads).
HIDP_STATUS_SUCCESS :: 0x0011_0000;
HIDP_INPUT :: 0;
HIDP_CAPS :: struct {
    usage: u16; usage_page: u16;
    input_report_length: u16; output_report_length: u16; feature_report_length: u16;
    reserved: [17] u16;
    link_collection_nodes: u16;
    input_button_caps: u16; input_value_caps: u16; input_data_indices: u16;
    output_button_caps: u16; output_value_caps: u16; output_data_indices: u16;
    feature_button_caps: u16; feature_value_caps: u16; feature_data_indices: u16;
}
HIDP_VALUE_CAPS :: struct {   // 72 bytes (hidpi.h)
    usage_page: u16; report_id: u8; is_alias: u8;
    bit_field: u16; link_collection: u16; link_usage: u16; link_usage_page: u16;
    is_range: u8; is_string_range: u8; is_designator_range: u8; is_absolute: u8; has_null: u8; reserved: u8;
    bit_size: u16; report_count: u16; reserved2: [5] u16;
    units_exp: u32; units: u32;
    logical_min: s32; logical_max: s32; physical_min: s32; physical_max: s32;
    usage_min: u16; usage_max: u16; rest: [12] u8;
}
HidP_GetCaps :: (preparsed: *void, caps: *HIDP_CAPS) -> s32 #foreign hid_input;
HidP_GetValueCaps :: (report_type: s32, caps: *HIDP_VALUE_CAPS, length: *u16, preparsed: *void) -> s32 #foreign hid_input;
HidP_GetUsages :: (report_type: s32, usage_page: u16, link: u16, usages: *u16, length: *u32, preparsed: *void, report: *u8, report_length: u32) -> s32 #foreign hid_input;
HidP_GetUsageValue :: (report_type: s32, usage_page: u16, link: u16, usage: u16, value: *u32, preparsed: *void, report: *u8, report_length: u32) -> s32 #foreign hid_input;
}

XINPUT_STATE :: struct {
    packet: u32;
    buttons: u16; left_trigger: u8; right_trigger: u8;
    lx: s16; ly: s16; rx: s16; ry: s16;
}
XInputGetState_Type :: #type (index: u32, state: *XINPUT_STATE) -> u32 #c_call;

#scope_export

Pad_Kind :: enum u8 { IGNORED; DUALSHOCK4; DUALSENSE; SWITCH_PRO; GENERIC; }

Axis :: struct { usage: u16; min, max: s32; }

Hid_Pad :: struct {
    device:   HANDLE;
    kind:     Pad_Kind;
    buttons:  u16;
    name:     string;
    preparsed: [] u8;          // generic pads: hid.dll's parser data
    axes:     [..] Axis;       // generic pads: X, Y, hat
    usb_handshake_done: bool;  // Switch Pro over USB
}

Controllers :: struct {
    keyboard:  u16;                     // set by the window procedure, from the keys held
    keys_down: [256] bool;              // by virtual-key code
    keyboard_tapped: u16;               // pressed since the game last read the pad: a tap shorter
                                        // than a frame (or made while a debugger holds the game) still counts
    pads:      [..] Hid_Pad;
    xinput_get: XInputGetState_Type;
    xinput_connected: [4] bool;
    xinput_retry: [4] u32;              // frame of the next try for an empty slot
    xinput_buttons: u16;
    lock:      Mutex;                   // pads (window thread) against reads (game thread)
}

controllers: Controllers;

#scope_file

STICK_THRESHOLD :: 0.5;   // of full deflection, for the stick-as-D-pad

// Face buttons by position: right, bottom, left, top.
FACE_RIGHT :: PAD_CIRCLE;
FACE_DOWN  :: PAD_CROSS;
FACE_LEFT  :: PAD_SQUARE;
FACE_UP    :: PAD_TRIANGLE;

stick_dpad :: (x: float, y: float) -> u16 {   // y down positive
    b: u16;
    if x < -STICK_THRESHOLD  b |= PAD_LEFT;
    if x >  STICK_THRESHOLD  b |= PAD_RIGHT;
    if y < -STICK_THRESHOLD  b |= PAD_UP;
    if y >  STICK_THRESHOLD  b |= PAD_DOWN;
    return b;
}

// A hat switch value 0-7 (N, NE, E, SE, S, SW, W, NW), anything else centred.
hat_dpad :: (hat: s64) -> u16 {
    if hat < 0 || hat > 7  return 0;
    HATS :: u16.[PAD_UP, PAD_UP | PAD_RIGHT, PAD_RIGHT, PAD_DOWN | PAD_RIGHT, PAD_DOWN, PAD_DOWN | PAD_LEFT, PAD_LEFT, PAD_UP | PAD_LEFT];
    return HATS[hat];
}

byte_stick :: (v: u8) -> float { return (cast(float) v - 128) / 128; }

// DualShock 4 and DualSense share the face/D-pad byte and most of the next one.
sony_buttons :: (face: u8, shoulders: u8) -> u16 {
    b := hat_dpad(face & 0xF);
    if face & 0x10  b |= FACE_LEFT;     // Square
    if face & 0x20  b |= FACE_DOWN;     // Cross
    if face & 0x40  b |= FACE_RIGHT;    // Circle
    if face & 0x80  b |= FACE_UP;       // Triangle
    if shoulders & 0x01  b |= PAD_L1;
    if shoulders & 0x02  b |= PAD_R1;
    if shoulders & 0x04  b |= PAD_L2;
    if shoulders & 0x08  b |= PAD_R2;
    if shoulders & 0x10  b |= PAD_SELECT;   // Share / Create
    if shoulders & 0x20  b |= PAD_START;    // Options
    if shoulders & 0x40  b |= PAD_L3;       // the stick clicks (not the game's: fast-forward)
    if shoulders & 0x80  b |= PAD_R3;
    return b;
}

// Reports (offsets include the report ID byte at 0).
parse_dualshock4 :: (r: [] u8) -> u16 {
    o := 1;
    if r[0] == 0x11 && r.count >= 12  o = 3;        // Bluetooth, full report
    else if r[0] != 0x01 || r.count < 8  return 0;  // USB, or Bluetooth's simple report
    b := sony_buttons(r[o + 4], r[o + 5]);
    return b | stick_dpad(byte_stick(r[o]), byte_stick(r[o + 1]));
}

parse_dualsense :: (r: [] u8) -> u16 {
    if r[0] == 0x01 && r.count >= 64 {      // USB
        return sony_buttons(r[8], r[9]) | stick_dpad(byte_stick(r[1]), byte_stick(r[2]));
    }
    if r[0] == 0x31 && r.count >= 12 {      // Bluetooth, full report
        return sony_buttons(r[9], r[10]) | stick_dpad(byte_stick(r[2]), byte_stick(r[3]));
    }
    if r[0] == 0x01 && r.count >= 10 {      // Bluetooth, simple report (DualShock 4 layout)
        return sony_buttons(r[5], r[6]) | stick_dpad(byte_stick(r[1]), byte_stick(r[2]));
    }
    return 0;
}

parse_switch_pro :: (r: [] u8) -> u16 {
    b: u16;
    if r[0] == 0x30 && r.count >= 12 {      // full report (USB after the handshake, or Bluetooth)
        right := r[3]; shared := r[4]; left := r[5];
        if right & 0x01  b |= FACE_LEFT;    // Y
        if right & 0x02  b |= FACE_UP;      // X
        if right & 0x04  b |= FACE_DOWN;    // B
        if right & 0x08  b |= FACE_RIGHT;   // A
        if right & 0x40  b |= PAD_R1;
        if right & 0x80  b |= PAD_R2;       // ZR
        if shared & 0x01  b |= PAD_SELECT;  // -
        if shared & 0x02  b |= PAD_START;   // +
        if shared & 0x04  b |= PAD_R3;      // the stick clicks
        if shared & 0x08  b |= PAD_L3;
        if left & 0x01  b |= PAD_DOWN;
        if left & 0x02  b |= PAD_UP;
        if left & 0x04  b |= PAD_RIGHT;
        if left & 0x08  b |= PAD_LEFT;
        if left & 0x40  b |= PAD_L1;
        if left & 0x80  b |= PAD_L2;        // ZL
        lx := cast(s64) r[6] | ((cast(s64) r[7] & 0xF) << 8);
        ly := (cast(s64) r[7] >> 4) | ((cast(s64) r[8]) << 4);
        b |= stick_dpad((cast(float) lx - 2048) / 2048, -(cast(float) ly - 2048) / 2048);
        return b;
    }
    if r[0] == 0x3F && r.count >= 4 {       // Bluetooth, simple HID report
        if r[1] & 0x01  b |= FACE_DOWN;     // B
        if r[1] & 0x02  b |= FACE_RIGHT;    // A
        if r[1] & 0x04  b |= FACE_LEFT;     // Y
        if r[1] & 0x08  b |= FACE_UP;       // X
        if r[1] & 0x10  b |= PAD_L1;
        if r[1] & 0x20  b |= PAD_R1;
        if r[1] & 0x40  b |= PAD_L2;
        if r[1] & 0x80  b |= PAD_R2;
        if r[2] & 0x01  b |= PAD_SELECT;
        if r[2] & 0x02  b |= PAD_START;
        b |= hat_dpad(cast(s64) r[3]);
        return b;
    }
    return 0;
}

// Generic: buttons 1-10 in the usual PC order (1 bottom, 2 right, 3 left,
// 4 top, 5/6 L1/R1, 7/8 L2/R2, 9 Select, 10 Start, 11/12 the stick clicks),
// X/Y and the hat.
GENERIC_BUTTONS :: u16.[FACE_DOWN, FACE_RIGHT, FACE_LEFT, FACE_UP, PAD_L1, PAD_R1, PAD_L2, PAD_R2, PAD_SELECT, PAD_START, PAD_L3, PAD_R3];

#if OS == .WINDOWS {
parse_generic :: (pad: *Hid_Pad, r: [] u8) -> u16 {
    if !pad.preparsed.count  return 0;
    b: u16;
    usages: [32] u16;
    count: u32 = usages.count;
    if HidP_GetUsages(HIDP_INPUT, 0x09, 0, usages.data, *count, pad.preparsed.data, r.data, cast(u32) r.count) == HIDP_STATUS_SUCCESS {
        for 0..cast(s64) count - 1 {
            u := cast(s64) usages[it];
            if u >= 1 && u <= GENERIC_BUTTONS.count  b |= GENERIC_BUTTONS[u - 1];
        }
    }
    x, y: float;
    for pad.axes {
        value: u32;
        if HidP_GetUsageValue(HIDP_INPUT, 0x01, 0, it.usage, *value, pad.preparsed.data, r.data, cast(u32) r.count) != HIDP_STATUS_SUCCESS  continue;
        v := cast(s64) value;
        if it.usage == 0x39 { b |= hat_dpad(v - it.min); continue; }
        if it.max <= it.min  continue;
        f := (cast(float) (v - it.min) / cast(float) (it.max - it.min)) * 2 - 1;
        if it.usage == 0x30  x = f;
        if it.usage == 0x31  y = f;
    }
    return b | stick_dpad(x, y);
}

device_string :: (device: HANDLE) -> string {
    size: u32;
    GetRawInputDeviceInfoW(device, RIDI_DEVICENAME, null, *size);
    if !size  return "";
    name := NewArray(size + 1, u16,, temp);
    if GetRawInputDeviceInfoW(device, RIDI_DEVICENAME, name.data, *size) == 0xFFFF_FFFF  return "";
    return copy_string(wide_to_utf8(name.data));
}

// The Switch Pro controller sends no input reports over USB until told to
// (handshake, then "USB only, no timeout").
switch_usb_handshake :: (pad: *Hid_Pad) {
    pad.usb_handshake_done = true;
    file := CreateFileW_(utf8_to_wide(pad.name,, temp), 0xC000_0000 /* read, write */, 0x3 /* share */, null, 3 /* OPEN_EXISTING */, 0, null);
    if file == INVALID_HANDLE_VALUE  return;
    defer CloseHandle_(file);
    for cmd: u8.[0x02, 0x04] {
        report: [64] u8;
        report[0] = 0x80; report[1] = cmd;
        written: u32;
        WriteFile_(file, report.data, report.count, *written, null);
    }
}

add_pad :: (device: HANDLE) -> *Hid_Pad {
    for * controllers.pads  if it.device == device  return it;
    pad := array_add(*controllers.pads);
    pad.device = device;
    pad.name = device_string(device);
    info: RID_DEVICE_INFO_HID;
    info.size = size_of(RID_DEVICE_INFO_HID);
    size: u32 = size_of(RID_DEVICE_INFO_HID);
    if GetRawInputDeviceInfoW(device, RIDI_DEVICEINFO, *info, *size) == 0xFFFF_FFFF || info.type != RIM_TYPEHID  return pad;
    upper := to_upper_copy(pad.name,, temp);
    if contains(upper, "IG_")  return pad;   // an XInput pad: read through XInput
    if info.vendor == 0x054C && array_find(u32.[0x05C4, 0x09CC, 0x0BA0], info.product)  pad.kind = .DUALSHOCK4;
    else if info.vendor == 0x054C && array_find(u32.[0x0CE6, 0x0DF2], info.product)  pad.kind = .DUALSENSE;
    else if info.vendor == 0x057E && info.product == 0x2009  pad.kind = .SWITCH_PRO;
    else {
        pad.kind = .GENERIC;
        size = 0;
        GetRawInputDeviceInfoW(device, RIDI_PREPARSEDDATA, null, *size);
        if size {
            pad.preparsed = NewArray(size, u8);
            GetRawInputDeviceInfoW(device, RIDI_PREPARSEDDATA, pad.preparsed.data, *size);
            caps: HIDP_CAPS;
            if HidP_GetCaps(pad.preparsed.data, *caps) == HIDP_STATUS_SUCCESS && caps.input_value_caps {
                count := caps.input_value_caps;
                vcaps := NewArray(count, HIDP_VALUE_CAPS,, temp);
                if HidP_GetValueCaps(HIDP_INPUT, vcaps.data, *count, pad.preparsed.data) == HIDP_STATUS_SUCCESS {
                    for 0..cast(s64) count - 1 {
                        v := vcaps[it];
                        if v.usage_page != 0x01 || v.is_range  continue;
                        if v.usage_min == 0x30 || v.usage_min == 0x31 || v.usage_min == 0x39
                            array_add(*pad.axes, .{v.usage_min, v.logical_min, v.logical_max});
                    }
                }
            }
        }
    }
    print("Controller: % (%:%)\n", pad.kind, formatInt(info.vendor, base = 16, minimum_digits = 4), formatInt(info.product, base = 16, minimum_digits = 4));
    return pad;
}
}

#scope_export

#if OS == .WINDOWS {
// Raw Input for joysticks and gamepads, delivered to the game window.
input_init :: (hwnd: HWND) {
    init(*controllers.lock);
    devices := RAWINPUTDEVICE.[
        .{0x01, 0x04, RIDEV_DEVNOTIFY, hwnd},   // joystick
        .{0x01, 0x05, RIDEV_DEVNOTIFY, hwnd},   // gamepad
    ];
    if !RegisterRawInputDevices(devices.data, devices.count, size_of(RAWINPUTDEVICE))  print("Raw Input isn't available; only the keyboard and XInput pads work\n");
    for name: string.["xinput1_4.dll", "xinput9_1_0.dll"] {
        lib := LoadLibraryW_(utf8_to_wide(name,, temp));
        if !lib  continue;
        controllers.xinput_get = cast(XInputGetState_Type) GetProcAddress_(lib, "XInputGetState");
        if controllers.xinput_get  break;
    }
}

// WM_INPUT (window thread).
input_raw :: (lparam: LPARAM) {
    size: u32;
    GetRawInputData(cast(HANDLE) lparam, RID_INPUT, null, *size, size_of(RAWINPUTHEADER));
    if size < size_of(RAWINPUTHEADER) + 8 || size > 4096  return;
    buffer: [4096] u8;
    if GetRawInputData(cast(HANDLE) lparam, RID_INPUT, buffer.data, *size, size_of(RAWINPUTHEADER)) == 0xFFFF_FFFF  return;
    header := cast(*RAWINPUTHEADER) buffer.data;
    if header.type != RIM_TYPEHID  return;
    report_size := (cast(*u32) (buffer.data + size_of(RAWINPUTHEADER))).*;
    report_count := (cast(*u32) (buffer.data + size_of(RAWINPUTHEADER) + 4)).*;
    if !report_size || !report_count  return;
    data := buffer.data + size_of(RAWINPUTHEADER) + 8;
    if size_of(RAWINPUTHEADER) + 8 + cast(s64) report_size * report_count > size  return;
    lock(*controllers.lock);
    defer unlock(*controllers.lock);
    pad := add_pad(header.device);
    if pad.kind == .SWITCH_PRO && !pad.usb_handshake_done && contains(to_upper_copy(pad.name,, temp), "USB#")  switch_usb_handshake(pad);
    // The latest report of the packet counts.
    r: [] u8;
    r.data = data + (cast(s64) report_count - 1) * report_size;
    r.count = report_size;
    if pad.kind == {
      case .DUALSHOCK4; pad.buttons = parse_dualshock4(r);
      case .DUALSENSE;  pad.buttons = parse_dualsense(r);
      case .SWITCH_PRO; pad.buttons = parse_switch_pro(r);
      case .GENERIC;    pad.buttons = parse_generic(pad, r);
    }
}

// WM_INPUT_DEVICE_CHANGE (window thread).
input_device_change :: (wparam: WPARAM, lparam: LPARAM) {
    lock(*controllers.lock);
    defer unlock(*controllers.lock);
    device := cast(HANDLE) lparam;
    if wparam == GIDC_ARRIVAL { add_pad(device); return; }
    for controllers.pads  if it.device == device {
        print("Controller removed: %\n", it.kind);
        array_unordered_remove_by_index(*controllers.pads, it_index);
        break;
    }
}
} else {
    // macOS: the keyboard only, until the controllers are ported
    // (NEXT_STEPS.md, macOS M5: IOHIDManager and GameController).
    input_init :: (window: *void) { init(*controllers.lock); }
}

// The window lost focus: nothing stays held.
input_release_all :: () {
    controllers.keyboard = 0;
    for * controllers.keys_down  it.* = false;
    controllers.keyboard_tapped = 0;
    lock(*controllers.lock);
    for * controllers.pads  it.buttons = 0;
    unlock(*controllers.lock);
}

// All controllers' buttons (game thread, once a frame). The gamepads' go
// through the player's remapping (settings.jai, pad_remap); a gamepad
// button turns the first port back from the mouse into a pad.
input_buttons :: () -> u16 {
    b := controllers.keyboard | controllers.keyboard_tapped;
    controllers.keyboard_tapped = 0;
    pads: u16;
    if controllers.xinput_get {
        frame := runtime.libetc.vblanks;
        controllers.xinput_buttons = 0;
        for i: 0..3 {
            if !controllers.xinput_connected[i] && frame < controllers.xinput_retry[i]  continue;   // an empty slot is slow to ask
            state: XINPUT_STATE;
            if controllers.xinput_get(cast(u32) i, *state) != 0 {
                if controllers.xinput_connected[i]  print("Xbox controller % removed\n", i + 1);
                controllers.xinput_connected[i] = false;
                controllers.xinput_retry[i] = frame + 120;
                continue;
            }
            if !controllers.xinput_connected[i]  print("Xbox controller % connected\n", i + 1);
            controllers.xinput_connected[i] = true;
            x := state.buttons;
            p: u16;
            if x & 0x0001  p |= PAD_UP;
            if x & 0x0002  p |= PAD_DOWN;
            if x & 0x0004  p |= PAD_LEFT;
            if x & 0x0008  p |= PAD_RIGHT;
            if x & 0x0010  p |= PAD_START;
            if x & 0x0020  p |= PAD_SELECT;     // Back / View
            if x & 0x0040  p |= PAD_L3;         // the stick clicks: not the game's (fast-forward)
            if x & 0x0080  p |= PAD_R3;
            if x & 0x0100  p |= PAD_L1;
            if x & 0x0200  p |= PAD_R1;
            if x & 0x1000  p |= FACE_DOWN;      // A
            if x & 0x2000  p |= FACE_RIGHT;     // B
            if x & 0x4000  p |= FACE_LEFT;      // X
            if x & 0x8000  p |= FACE_UP;        // Y
            if state.left_trigger > 64   p |= PAD_L2;
            if state.right_trigger > 64  p |= PAD_R2;
            p |= stick_dpad(cast(float) state.lx / 32768, -cast(float) state.ly / 32768);
            controllers.xinput_buttons |= p;
        }
        pads |= controllers.xinput_buttons;
    }
    if controllers.pads.count {
        lock(*controllers.lock);
        for controllers.pads  pads |= it.buttons;
        unlock(*controllers.lock);
    }
    if pads  mouse_mode_off();
    return b | pad_remap(pads);
}
