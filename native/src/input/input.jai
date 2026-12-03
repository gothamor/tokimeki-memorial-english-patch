// Controllers, written from scratch (docs/native-port.md "P4"). Everything
// becomes the first PlayStation pad's digital buttons (PAD_*), OR-ed
// together: the keyboard (game_window.jai), Xbox pads through XInput, and
// HID gamepads through Raw Input: DualShock 4, DualSense and Switch Pro
// reports parsed here, any other gamepad through hid.dll's report parser.
// On macOS the same reports come from IOKit's HID manager (any other
// gamepad read element by element), and Xbox pads through the
// GameController framework.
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

Axis :: struct { usage: u16; min, max: s32; element: *void; /* macOS: its IOHIDElement */ }

Hid_Pad :: struct {
    device:   HANDLE;
    kind:     Pad_Kind;
    buttons:  u16;
    name:     string;
    preparsed: [] u8;          // generic pads: hid.dll's parser data
    axes:     [..] Axis;       // generic pads: X, Y, hat
    usb_handshake_done: bool;  // Switch Pro over USB
    // macOS
    report:   [] u8;           // where IOKit writes the input reports
    button_elements: [12] *void;  // generic pads: buttons 1-12 (IOHIDElements)
    // Linux (evdev)
    fd:       s32 = -1;
    path:     string;          // /dev/input/eventN
    ev_keys:  u16;             // the buttons held (EV_KEY)
    ev_axes:  [6] Ev_Axis;     // X, Y, the hat's X and Y, the two triggers
    analog_triggers: bool;     // L2/R2 only as axes (Xbox pads)
}

Ev_Axis :: struct { code: u16; value, min, max: s32; present: bool; }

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
    gc_buttons: u16;                    // macOS: Xbox pads (GameController), polled on the window thread
    gc_count:  s64;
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
                            array_add(*pad.axes, .{v.usage_min, v.logical_min, v.logical_max, null});
                    }
                }
            }
        }
    }
    print("Controller: % (%:%)\n", pad.kind, formatInt(info.vendor, base = 16, minimum_digits = 4), formatInt(info.product, base = 16, minimum_digits = 4));
    return pad;
}
} else #if OS == .MACOS {
// macOS: IOKit's HID manager calls these on the main run loop (the window
// thread, as WM_INPUT on Windows).
iokit_input          :: #library,system,link_always "IOKit";
gamecontroller_input :: #library,system,link_always "GameController";
IOHIDManagerCreate :: (allocator: *void, options: u32) -> *void #foreign iokit_input;
IOHIDManagerSetDeviceMatchingMultiple :: (manager: *void, multiple: *void) #foreign iokit_input;
IOHIDManagerRegisterDeviceMatchingCallback :: (manager: *void, callback: Hid_Device_Callback, user: *void) #foreign iokit_input;
IOHIDManagerRegisterDeviceRemovalCallback :: (manager: *void, callback: Hid_Device_Callback, user: *void) #foreign iokit_input;
IOHIDManagerScheduleWithRunLoop :: (manager: *void, run_loop: *void, mode: *void) #foreign iokit_input;
IOHIDManagerOpen :: (manager: *void, options: u32) -> s32 #foreign iokit_input;
IOHIDDeviceGetProperty :: (device: *void, key: *void) -> *void #foreign iokit_input;
IOHIDDeviceRegisterInputReportCallback :: (device: *void, report: *u8, length: s64, callback: Hid_Report_Callback, user: *void) #foreign iokit_input;
IOHIDDeviceSetReport :: (device: *void, type: u32, report_id: s64, report: *u8, length: s64) -> s32 #foreign iokit_input;
IOHIDDeviceCopyMatchingElements :: (device: *void, matching: *void, options: u32) -> *void #foreign iokit_input;
IOHIDDeviceGetValue :: (device: *void, element: *void, value: **void) -> s32 #foreign iokit_input;
IOHIDElementGetUsagePage :: (element: *void) -> u32 #foreign iokit_input;
IOHIDElementGetUsage :: (element: *void) -> u32 #foreign iokit_input;
IOHIDElementGetLogicalMin :: (element: *void) -> s64 #foreign iokit_input;
IOHIDElementGetLogicalMax :: (element: *void) -> s64 #foreign iokit_input;
IOHIDValueGetIntegerValue :: (value: *void) -> s64 #foreign iokit_input;
CFRunLoopGetMain :: () -> *void #foreign iokit_input;   // CoreFoundation, through IOKit's
CFRelease_input :: (cf: *void) #foreign iokit_input "CFRelease";

Hid_Device_Callback :: #type (user: *void, result: s32, sender: *void, device: *void) #c_call;
Hid_Report_Callback :: #type (user: *void, result: s32, sender: *void, type: u32, report_id: u32, report: *u8, length: s64) #c_call;

hid_context: #Context;

// A device property as a number (an NSNumber is a CFNumber), 0 if none.
hid_number :: (device: *void, key: string) -> s64 {
    n := IOHIDDeviceGetProperty(device, ns_string(key));
    if !n || !objc_msg(n, "respondsToSelector:", s8, objc_sel("longLongValue"))  return 0;
    return objc_msg(n, "longLongValue", s64);
}

hid_string :: (device: *void, key: string) -> string {
    v := IOHIDDeviceGetProperty(device, ns_string(key));
    if !v || !objc_msg(v, "respondsToSelector:", s8, objc_sel("UTF8String"))  return "";
    return from_ns_string(v);
}

hid_element_value :: (device: *void, element: *void) -> s64 {
    value: *void;
    if !element || IOHIDDeviceGetValue(device, element, *value) != 0 || !value  return 0;
    return IOHIDValueGetIntegerValue(value);
}

// Generic: as on Windows, read from the elements' latest values.
parse_generic :: (pad: *Hid_Pad) -> u16 {
    b: u16;
    for el, i: pad.button_elements  if el && hid_element_value(pad.device, el)  b |= GENERIC_BUTTONS[i];
    x, y: float;
    for pad.axes {
        v := hid_element_value(pad.device, it.element);
        if it.usage == 0x39 { b |= hat_dpad(v - it.min); continue; }
        if it.max <= it.min  continue;
        f := (cast(float) (v - it.min) / cast(float) (it.max - it.min)) * 2 - 1;
        if it.usage == 0x30  x = f;
        if it.usage == 0x31  y = f;
    }
    return b | stick_dpad(x, y);
}

add_pad :: (device: *void) -> *Hid_Pad {
    for * controllers.pads  if it.device == device  return it;
    pad := array_add(*controllers.pads);
    pad.device = device;
    pad.name = copy_string(hid_string(device, "Product"));
    vendor := hid_number(device, "VendorID");
    product := hid_number(device, "ProductID");
    if vendor == 0x045E  return pad;   // Microsoft: an Xbox pad, read through GameController
    if vendor == 0x054C && array_find(s64.[0x05C4, 0x09CC, 0x0BA0], product)  pad.kind = .DUALSHOCK4;
    else if vendor == 0x054C && array_find(s64.[0x0CE6, 0x0DF2], product)  pad.kind = .DUALSENSE;
    else if vendor == 0x057E && product == 0x2009  pad.kind = .SWITCH_PRO;
    else {
        pad.kind = .GENERIC;
        elements := IOHIDDeviceCopyMatchingElements(device, null, 0);
        if elements {
            defer CFRelease_input(elements);
            for 0..objc_msg(elements, "count", s64) - 1 {
                el := objc_msg(elements, "objectAtIndex:", *void, cast(u64) it);
                page := IOHIDElementGetUsagePage(el);
                usage := IOHIDElementGetUsage(el);
                if page == 0x09 && usage >= 1 && usage <= GENERIC_BUTTONS.count {
                    if !pad.button_elements[usage - 1]  pad.button_elements[usage - 1] = el;
                } else if page == 0x01 && (usage == 0x30 || usage == 0x31 || usage == 0x39) {
                    found := false;
                    for pad.axes  if it.usage == usage  found = true;
                    if !found  array_add(*pad.axes, .{cast(u16) usage, cast(s32) IOHIDElementGetLogicalMin(el), cast(s32) IOHIDElementGetLogicalMax(el), el});
                }
            }
        }
    }
    size := hid_number(device, "MaxInputReportSize");
    if size <= 0 || size > 4096  size = 64;
    pad.report = NewArray(size, u8);   // on the heap: IOKit keeps writing here while the pad is there
    IOHIDDeviceRegisterInputReportCallback(device, pad.report.data, size, hid_report, null);
    // The Switch Pro controller sends no input reports over USB until told
    // to (handshake, then "USB only, no timeout").
    if pad.kind == .SWITCH_PRO && hid_string(device, "Transport") == "USB" {
        pad.usb_handshake_done = true;
        for cmd: u8.[0x02, 0x04] {
            report: [64] u8;
            report[0] = 0x80; report[1] = cmd;
            IOHIDDeviceSetReport(device, 1 /* output */, 0x80, report.data, report.count);
        }
    }
    print("Controller: % (%:%)\n", pad.kind, formatInt(vendor, base = 16, minimum_digits = 4), formatInt(product, base = 16, minimum_digits = 4));
    return pad;
}

hid_added :: (user: *void, result: s32, sender: *void, device: *void) #c_call {
    push_context hid_context {
        lock(*controllers.lock);
        defer unlock(*controllers.lock);
        add_pad(device);
    }
}

hid_removed :: (user: *void, result: s32, sender: *void, device: *void) #c_call {
    push_context hid_context {
        lock(*controllers.lock);
        defer unlock(*controllers.lock);
        for controllers.pads  if it.device == device {
            if it.kind != .IGNORED  print("Controller removed: %\n", it.kind);
            // The report buffer is left: IOKit may still hold it.
            array_unordered_remove_by_index(*controllers.pads, it_index);
            break;
        }
    }
}

hid_report :: (user: *void, result: s32, sender: *void, type: u32, report_id: u32, report: *u8, length: s64) #c_call {
    push_context hid_context {
        if result != 0 || length <= 0  return;
        lock(*controllers.lock);
        defer unlock(*controllers.lock);
        for * pad: controllers.pads  if pad.device == sender {
            // The report as on Windows: its ID byte first.
            r: [] u8;
            r.data = report; r.count = length;
            if pad.kind == {
              case .DUALSHOCK4; pad.buttons = parse_dualshock4(r);
              case .DUALSENSE;  pad.buttons = parse_dualsense(r);
              case .SWITCH_PRO; pad.buttons = parse_switch_pro(r);
              case .GENERIC;    pad.buttons = parse_generic(pad);
            }
            break;
        }
    }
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
} else #if OS == .MACOS {
// Joysticks and gamepads through IOKit's HID manager, on the main run loop
// (the window's pump runs it). No permission is asked for: only gamepads
// and joysticks are matched, not keyboards.
input_init :: (window: *void) {
    init(*controllers.lock);
    hid_context = context;
    manager := IOHIDManagerCreate(null, 0);
    if !manager { print("The HID manager isn't available; only the keyboard and Xbox pads work\n"); return; }
    matches := objc_msg(objc_class("NSMutableArray"), "array", *void);
    for usage: s32.[0x04 /* joystick */, 0x05 /* gamepad */] {
        d := objc_msg(objc_class("NSMutableDictionary"), "dictionary", *void);
        objc_send(d, "setObject:forKey:", objc_msg(objc_class("NSNumber"), "numberWithInt:", *void, cast(s32) 0x01), ns_string("DeviceUsagePage"));
        objc_send(d, "setObject:forKey:", objc_msg(objc_class("NSNumber"), "numberWithInt:", *void, usage), ns_string("DeviceUsage"));
        objc_send(matches, "addObject:", d);
    }
    IOHIDManagerSetDeviceMatchingMultiple(manager, matches);
    IOHIDManagerRegisterDeviceMatchingCallback(manager, hid_added, null);
    IOHIDManagerRegisterDeviceRemovalCallback(manager, hid_removed, null);
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), ns_string("kCFRunLoopCommonModes"));
    result := IOHIDManagerOpen(manager, 0);
    if result != 0  print("The HID manager didn't open (0x%); only the keyboard and Xbox pads work\n", formatInt(cast,no_check(u32) result, base = 16));
}

// Xbox pads, through the GameController framework (window thread, each
// pump: its objects belong to the main thread). The other pads it knows
// come through the HID manager, so they're skipped here.
input_poll :: () {
    list := objc_msg(objc_class("GCController"), "controllers", *void);
    count := ifx list then objc_msg(list, "count", s64) else 0;
    b: u16;
    xbox := 0;
    for 0..count - 1 {
        c := objc_msg(list, "objectAtIndex:", *void, cast(u64) it);
        category := from_ns_string(objc_msg(c, "productCategory", *void),, temp);
        if !contains(category, "Xbox")  continue;
        pad := objc_msg(c, "extendedGamepad", *void);
        if !pad  continue;
        xbox += 1;
        pressed :: (element: string) -> bool #expand {
            e := objc_msg(pad, element, *void);
            return e && objc_msg(e, "isPressed", s8) != 0;
        }
        if pressed("buttonA")  b |= FACE_DOWN;
        if pressed("buttonB")  b |= FACE_RIGHT;
        if pressed("buttonX")  b |= FACE_LEFT;
        if pressed("buttonY")  b |= FACE_UP;
        if pressed("leftShoulder")   b |= PAD_L1;
        if pressed("rightShoulder")  b |= PAD_R1;
        if pressed("leftTrigger")    b |= PAD_L2;
        if pressed("rightTrigger")   b |= PAD_R2;
        if pressed("buttonMenu")     b |= PAD_START;
        if pressed("buttonOptions")  b |= PAD_SELECT;    // View
        if pressed("leftThumbstickButton")   b |= PAD_L3;
        if pressed("rightThumbstickButton")  b |= PAD_R3;
        dpad := objc_msg(pad, "dpad", *void);
        direction :: (name: string) -> bool #expand {
            e := objc_msg(dpad, name, *void);
            return e && objc_msg(e, "isPressed", s8) != 0;
        }
        if direction("up")     b |= PAD_UP;
        if direction("down")   b |= PAD_DOWN;
        if direction("left")   b |= PAD_LEFT;
        if direction("right")  b |= PAD_RIGHT;
        stick := objc_msg(pad, "leftThumbstick", *void);
        x := objc_msg(objc_msg(stick, "xAxis", *void), "value", float32);
        y := objc_msg(objc_msg(stick, "yAxis", *void), "value", float32);
        b |= stick_dpad(x, -y);   // up is positive here
    }
    if xbox != controllers.gc_count {
        print("Xbox controllers: %\n", xbox);
        controllers.gc_count = xbox;
    }
    controllers.gc_buttons = b;
}
} else #if OS == .LINUX {
// Gamepads and joysticks through evdev (/dev/input/event*), read on the
// window thread each pump (input_poll), without blocking. The kernel's
// drivers (hid-playstation, hid-sony, hid-nintendo, xpad, hid-generic)
// already give buttons by position (BTN_SOUTH is the bottom face button
// on every pad), so one table serves them all. The logged-in user can
// read joystick nodes (systemd's uaccess), no udev rules needed. Pads
// come and go: inotify on /dev/input. The motion sensors and touchpads of
// Sony pads are nodes of their own, skipped. SDL's
// SDL_GAMECONTROLLER_IGNORE_DEVICES (and _EXCEPT), which Steam sets for
// the games it starts while Steam Input stands in for the real pad, are
// honoured, so a pad doesn't count twice.
input_init :: (window: *void) {
    init(*controllers.lock);
    ev_inotify = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if ev_inotify >= 0  inotify_add_watch(ev_inotify, "/dev/input", IN_CREATE | IN_ATTRIB | IN_DELETE);
    dir := opendir("/dev/input");
    if dir {
        while true {
            entry := readdir(dir);
            if !entry  break;
            name := to_string(entry.d_name.data);
            if begins_with(name, "event")  ev_open(tprint("/dev/input/%", name));
        }
        closedir(dir);
    }
    if !controllers.pads.count  print("No gamepad yet (the keyboard plays; a pad plugged in later is found)\n");
}

// The pads' events since the last pump; pads plugged in or out.
input_poll :: () {
    if ev_inotify >= 0 {
        buffer: [4096] u8 #align 8;
        while true {
            n := read(ev_inotify, buffer.data, buffer.count);
            if n <= 0  break;
            at: s64 = 0;
            while at + 16 <= n {
                e := cast(*Inotify_Event) (buffer.data + at);
                name := to_string(buffer.data + at + 16);
                at += 16 + e.len;
                if !begins_with(name, "event")  continue;
                path := tprint("/dev/input/%", name);
                if e.mask & (IN_CREATE | IN_ATTRIB)  ev_open(path);   // (the permissions come a moment after the node)
            }
        }
    }
    gone := -1;
    for * pad, i: controllers.pads {
        if pad.fd < 0  continue;
        events: [64] Input_Event;
        while true {
            n := read(pad.fd, events.data, size_of(type_of(events)));
            if n < 0 {
                if errno() != EAGAIN  gone = i;   // ENODEV: unplugged
                break;
            }
            if n == 0  break;
            changed := false;
            for k: 0..n / size_of(Input_Event) - 1 {
                e := *events[k];
                if e.type == EV_KEY {
                    bit := ev_button(pad, e.code);
                    if bit { if e.value  pad.ev_keys |= bit; else pad.ev_keys &= ~bit; changed = true; }
                } else if e.type == EV_ABS {
                    for * a: pad.ev_axes  if a.present && a.code == e.code { a.value = e.value; changed = true; }
                } else if e.type == EV_SYN && e.code == SYN_DROPPED {
                    ev_read_state(pad);   // the kernel's queue overflowed: read the state as it is
                    changed = true;
                }
            }
            if changed {
                b := ev_buttons(pad);
                lock(*controllers.lock);
                pad.buttons = b;
                unlock(*controllers.lock);
            }
            if n < size_of(type_of(events))  break;
        }
    }
    if gone >= 0 {
        pad := *controllers.pads[gone];
        print("Controller removed: % (%)\n", pad.name, pad.kind);
        close(pad.fd);
        free(pad.path);
        free(pad.name);
        lock(*controllers.lock);
        array_unordered_remove_by_index(*controllers.pads, gone);
        unlock(*controllers.lock);
    }
}

#scope_file

ev_inotify: s32 = -1;

Input_Event :: struct { sec, usec: s64; type, code: u16; value: s32; }   // struct input_event (64-bit)
Inotify_Event :: struct { wd: s32; mask: u32; cookie: u32; len: u32; }
Input_Id :: struct { bustype, vendor, product, version: u16; }
Abs_Info :: struct { value, minimum, maximum, fuzz, flat, resolution: s32; }

EV_SYN :: 0;
EV_KEY :: 1;
EV_ABS :: 3;
SYN_DROPPED :: 3;
ABS_X :: 0x00; ABS_Y :: 0x01; ABS_Z :: 0x02; ABS_RZ :: 0x05; ABS_HAT0X :: 0x10; ABS_HAT0Y :: 0x11;
BTN_JOYSTICK :: 0x120;
BTN_SOUTH :: 0x130;
BTN_TL2 :: 0x138;
BTN_DPAD_UP :: 0x220;
INPUT_PROP_ACCELEROMETER :: 6;
KEY_MAX :: 0x2FF;

IN_NONBLOCK :: 0x800;
IN_CLOEXEC  :: 0x80000;
IN_ATTRIB   :: 0x4;
IN_CREATE   :: 0x100;
IN_DELETE   :: 0x200;
O_RDONLY_EV :: 0;
O_NONBLOCK_EV :: 0x800;
O_CLOEXEC_EV :: 0x80000;
EAGAIN :: 11;

libc_input :: #library,system "libc";
inotify_init1 :: (flags: s32) -> s32 #foreign libc_input;
inotify_add_watch :: (fd: s32, path: *u8, mask: u32) -> s32 #foreign libc_input;

ioc_read :: (nr: u64, size: u64) -> u64 { return (2 << 30) | (size << 16) | (cast(u64) #char "E" << 8) | nr; }

bit_set :: (bits: [] u8, n: s64) -> bool { return n / 8 < bits.count && (bits[n / 8] & (1 << (n % 8))) != 0; }

// The pads SDL_GAMECONTROLLER_IGNORE_DEVICES lists ("0xVVVV/0xPPPP,..."),
// or all but those _EXCEPT lists.
ev_ignored :: (vendor: u16, product: u16) -> bool {
    listed :: (name: string) -> bool, bool #expand {
        v := getenv(temp_c_string(name));
        if !v || !v[0]  return false, false;
        for item: split(to_string(v), ",",, temp) {
            parts := split(trim(item), "/",, temp);
            if parts.count != 2  continue;
            hex :: (text: string) -> s64 {
                t := trim(text);
                if begins_with(t, "0x") || begins_with(t, "0X")  t = slice(t, 2, t.count - 2);
                value, ok := string_to_int(t, base = 16);
                return ifx ok then value else -1;
            }
            if hex(parts[0]) == vendor && hex(parts[1]) == product  return true, true;
        }
        return true, false;
    }
    set, found := listed("SDL_GAMECONTROLLER_IGNORE_DEVICES");
    if set && found  return true;
    set, found = listed("SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT");
    if set && !found  return true;
    return false;
}

ev_open :: (path: string) {
    for controllers.pads  if it.path == path  return;
    fd := open(temp_c_string(path), O_RDONLY_EV | O_NONBLOCK_EV | O_CLOEXEC_EV);
    if fd < 0  return;   // not ours to read (a keyboard's, or the permissions aren't there yet)
    keep := false;
    defer if !keep  close(fd);

    keys: [KEY_MAX / 8 + 1] u8;
    if ioctl(fd, ioc_read(0x20 + EV_KEY, keys.count), keys.data) < 0  return;
    gamepad := bit_set(keys, BTN_SOUTH);
    joystick := bit_set(keys, BTN_JOYSTICK);
    if !gamepad && !joystick  return;   // a keyboard, a mouse, a touchpad...
    props: [8] u8;
    ioctl(fd, ioc_read(0x09, props.count), props.data);
    if bit_set(props, INPUT_PROP_ACCELEROMETER)  return;   // a Sony pad's motion sensors
    id: Input_Id;
    ioctl(fd, ioc_read(0x02, size_of(Input_Id)), *id);
    if ev_ignored(id.vendor, id.product)  return;
    name_buffer: [128] u8;
    n := ioctl(fd, ioc_read(0x06, name_buffer.count - 1), name_buffer.data);
    name := ifx n > 0 then to_string(name_buffer.data) else "a controller";

    pad: Hid_Pad;
    pad.fd = fd;
    pad.path = copy_string(path);
    pad.name = copy_string(name);
    if id.vendor == 0x054C && array_find(u16.[0x05C4, 0x09CC, 0x0BA0], id.product)  pad.kind = .DUALSHOCK4;
    else if id.vendor == 0x054C && array_find(u16.[0x0CE6, 0x0DF2], id.product)  pad.kind = .DUALSENSE;
    else if id.vendor == 0x057E && id.product == 0x2009  pad.kind = .SWITCH_PRO;
    else pad.kind = .GENERIC;
    absbits: [8] u8;
    ioctl(fd, ioc_read(0x20 + EV_ABS, absbits.count), absbits.data);
    CODES :: u16.[ABS_X, ABS_Y, ABS_HAT0X, ABS_HAT0Y, ABS_Z, ABS_RZ];
    for code, i: CODES {
        if !bit_set(absbits, code)  continue;
        // The triggers as axes only for a gamepad without L2/R2 buttons (an
        // Xbox pad); a joystick's Z is its throttle.
        if i >= 4 && (!gamepad || bit_set(keys, BTN_TL2))  continue;
        pad.ev_axes[i] = .{code = code, present = true};
    }
    pad.analog_triggers = pad.ev_axes[4].present;
    ev_read_state(*pad);
    pad.buttons = ev_buttons(*pad);
    lock(*controllers.lock);
    array_add(*controllers.pads, pad);
    unlock(*controllers.lock);
    keep = true;
    print("Controller: % (%, %:%)\n", pad.name, pad.kind, formatInt(id.vendor, base = 16, minimum_digits = 4), formatInt(id.product, base = 16, minimum_digits = 4));
}

// The buttons and axes as they are now (on opening, and after the kernel
// dropped events).
ev_read_state :: (pad: *Hid_Pad) {
    keys: [KEY_MAX / 8 + 1] u8;
    pad.ev_keys = 0;
    if ioctl(pad.fd, ioc_read(0x18, keys.count), keys.data) >= 0 {
        for code: 0x120..0x223  if bit_set(keys, code)  pad.ev_keys |= ev_button(pad, cast(u16) code);
    }
    for * a: pad.ev_axes {
        if !a.present  continue;
        info: Abs_Info;
        if ioctl(pad.fd, ioc_read(0x40 + cast(u64) a.code, size_of(Abs_Info)), *info) < 0  continue;
        a.value, a.min, a.max = info.value, info.minimum, info.maximum;
    }
}

// A key code as a pad button, by position.
ev_button :: (pad: *Hid_Pad, code: u16) -> u16 {
    if code >= BTN_JOYSTICK && code < BTN_JOYSTICK + 12 && !(code >= BTN_SOUTH) {
        return GENERIC_BUTTONS[code - BTN_JOYSTICK];   // a joystick's buttons 1-12, in the usual PC order
    }
    if code == {
      case 0x130; return FACE_DOWN;     // BTN_SOUTH (Cross, A, Nintendo's B)
      case 0x131; return FACE_RIGHT;    // BTN_EAST
      case 0x133; return FACE_UP;       // BTN_NORTH
      case 0x134; return FACE_LEFT;     // BTN_WEST
      case 0x136; return PAD_L1;
      case 0x137; return PAD_R1;
      case 0x138; return PAD_L2;
      case 0x139; return PAD_R2;
      case 0x13A; return PAD_SELECT;    // Share / Create / View / -
      case 0x13B; return PAD_START;     // Options / Menu / +
      case 0x13D; return PAD_L3;        // the stick clicks (not the game's: fast-forward)
      case 0x13E; return PAD_R3;
      case 0x220; return PAD_UP;        // BTN_DPAD_* (pads whose D-pad isn't a hat)
      case 0x221; return PAD_DOWN;
      case 0x222; return PAD_LEFT;
      case 0x223; return PAD_RIGHT;
    }
    return 0;
}

ev_buttons :: (pad: *Hid_Pad) -> u16 {
    b := pad.ev_keys;
    norm :: (a: Ev_Axis) -> float {
        if !a.present || a.max <= a.min  return 0;
        return (cast(float) (a.value - a.min) / (a.max - a.min)) * 2 - 1;
    }
    b |= stick_dpad(norm(pad.ev_axes[0]), norm(pad.ev_axes[1]));
    hx := pad.ev_axes[2]; hy := pad.ev_axes[3];
    if hx.present && hx.value < 0  b |= PAD_LEFT;
    if hx.present && hx.value > 0  b |= PAD_RIGHT;
    if hy.present && hy.value < 0  b |= PAD_UP;
    if hy.present && hy.value > 0  b |= PAD_DOWN;
    if pad.analog_triggers {
        if norm(pad.ev_axes[4]) > 0  b |= PAD_L2;   // past half way
        if norm(pad.ev_axes[5]) > 0  b |= PAD_R2;
    }
    return b;
}
#scope_export
}

// The window lost focus: nothing stays held.
input_release_all :: () {
    controllers.keyboard = 0;
    for * controllers.keys_down  it.* = false;
    controllers.keyboard_tapped = 0;
    lock(*controllers.lock);
    for * controllers.pads  it.buttons = 0;
    unlock(*controllers.lock);
    controllers.gc_buttons = 0;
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
    pads |= controllers.gc_buttons;   // macOS's Xbox pads (0 on Windows: XInput above)
    if controllers.pads.count {
        lock(*controllers.lock);
        for controllers.pads  pads |= it.buttons;
        unlock(*controllers.lock);
    }
    if pads  mouse_mode_off();
    return b | pad_remap(pads);
}
