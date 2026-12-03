// Calling Objective-C (AppKit, Metal, QuartzCore) from Jai on macOS: the
// runtime's own functions, and `objc_msg`/`objc_send` to send a message with typed
// arguments (objc_msgSend cast to the method's C signature). Used by the
// window (window_macos.jai) and the renderer (metal.jai) instead of the
// Objective_C module's bindings, which miss most of what they need.
//
//   view := objc_msg(window, "contentView", *void);
//   objc_send(window, "setTitle:", ns_string("Hi"));
//   frame := msg_rect(view, "bounds");
//
// Selectors are looked up by name (sel_registerName is a hash lookup).
// Names must be string literals: they're passed as C strings.

objc_lib       :: #library,system "libobjc";
foundation_lib :: #library,system,link_always "Foundation";
appkit_lib     :: #library,system,link_always "AppKit";
quartz_lib     :: #library,system,link_always "QuartzCore";
metal_lib      :: #library,system,link_always "Metal";
coregraphics_lib :: #library,system "CoreGraphics";

// objc_msgSend's address, looked up once: declaring it #foreign clashes
// with the Objective_C module's declaration (another type), which some
// modules pull in on x86-64.
objc_msgSend_ :: () -> *void #expand {
    if !objc_msgSend_address  objc_msgSend_address = dlsym(cast(*void) -2 /* RTLD_DEFAULT */, "objc_msgSend");
    return objc_msgSend_address;
}
// On x86-64 a struct of more than 16 bytes (NSRect) comes back through a
// hidden pointer, which needs the _stret entry point.
objc_msgSend_stret_ :: () -> *void #expand {
    #if CPU == .X64 {
        if !objc_msgSend_stret_address  objc_msgSend_stret_address = dlsym(cast(*void) -2, "objc_msgSend_stret");
        return objc_msgSend_stret_address;
    } else {
        return objc_msgSend_();
    }
}
objc_msgSend_address: *void;
objc_msgSend_stret_address: *void;
sel_registerName_       :: (name: *u8) -> *void #foreign objc_lib "sel_registerName";
objc_getClass_          :: (name: *u8) -> *void #foreign objc_lib "objc_getClass";
objc_getProtocol_       :: (name: *u8) -> *void #foreign objc_lib "objc_getProtocol";
objc_allocateClassPair_ :: (super: *void, name: *u8, extra: u64) -> *void #foreign objc_lib "objc_allocateClassPair";
objc_registerClassPair_ :: (cls: *void) #foreign objc_lib "objc_registerClassPair";
class_addMethod_        :: (cls: *void, sel: *void, imp: *void, types: *u8) -> s8 #foreign objc_lib "class_addMethod";
class_addProtocol_      :: (cls: *void, protocol: *void) -> s8 #foreign objc_lib "class_addProtocol";
objc_autoreleasePoolPush :: () -> *void #foreign objc_lib;
objc_autoreleasePoolPop  :: (pool: *void) #foreign objc_lib;

NSPoint :: struct { x, y: float64; }
NSSize  :: struct { width, height: float64; }
NSRect  :: struct { origin: NSPoint; size: NSSize; }

YES_ : s8 : 1;
NO_  : s8 : 0;

objc_sel :: ($name: string) -> *void { return sel_registerName_(name.data); }
objc_class :: ($name: string) -> *void { return objc_getClass_(name.data); }

// A message that returns a value of type R.
objc_msg :: (self: *void, $name: string, $R: Type) -> R {
    F :: #type (*void, *void) -> R #c_call;
    return (cast(F) objc_msgSend_())(self, sel_registerName_(name.data));
}
objc_msg :: (self: *void, $name: string, $R: Type, a: $A) -> R {
    F :: #type (*void, *void, A) -> R #c_call;
    return (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a);
}
objc_msg :: (self: *void, $name: string, $R: Type, a: $A, b: $B) -> R {
    F :: #type (*void, *void, A, B) -> R #c_call;
    return (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b);
}
objc_msg :: (self: *void, $name: string, $R: Type, a: $A, b: $B, c: $C) -> R {
    F :: #type (*void, *void, A, B, C) -> R #c_call;
    return (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b, c);
}
objc_msg :: (self: *void, $name: string, $R: Type, a: $A, b: $B, c: $C, d: $D) -> R {
    F :: #type (*void, *void, A, B, C, D) -> R #c_call;
    return (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b, c, d);
}
objc_msg :: (self: *void, $name: string, $R: Type, a: $A, b: $B, c: $C, d: $D, e: $E) -> R {
    F :: #type (*void, *void, A, B, C, D, E) -> R #c_call;
    return (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b, c, d, e);
}

// A message that returns nothing.
objc_send :: (self: *void, $name: string) {
    F :: #type (*void, *void) #c_call;
    (cast(F) objc_msgSend_())(self, sel_registerName_(name.data));
}
objc_send :: (self: *void, $name: string, a: $A) {
    F :: #type (*void, *void, A) #c_call;
    (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a);
}
objc_send :: (self: *void, $name: string, a: $A, b: $B) {
    F :: #type (*void, *void, A, B) #c_call;
    (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b);
}
objc_send :: (self: *void, $name: string, a: $A, b: $B, c: $C) {
    F :: #type (*void, *void, A, B, C) #c_call;
    (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b, c);
}
objc_send :: (self: *void, $name: string, a: $A, b: $B, c: $C, d: $D) {
    F :: #type (*void, *void, A, B, C, D) #c_call;
    (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b, c, d);
}
objc_send :: (self: *void, $name: string, a: $A, b: $B, c: $C, d: $D, e: $E) {
    F :: #type (*void, *void, A, B, C, D, E) #c_call;
    (cast(F) objc_msgSend_())(self, sel_registerName_(name.data), a, b, c, d, e);
}

// Messages that return an NSRect (see objc_msgSend_stret_).
objc_rect :: (self: *void, $name: string) -> NSRect {
    F :: #type (*void, *void) -> NSRect #c_call;
    return (cast(F) objc_msgSend_stret_())(self, sel_registerName_(name.data));
}
objc_rect :: (self: *void, $name: string, a: $A) -> NSRect {
    F :: #type (*void, *void, A) -> NSRect #c_call;
    return (cast(F) objc_msgSend_stret_())(self, sel_registerName_(name.data), a);
}
objc_rect :: (self: *void, $name: string, a: $A, b: $B) -> NSRect {
    F :: #type (*void, *void, A, B) -> NSRect #c_call;
    return (cast(F) objc_msgSend_stret_())(self, sel_registerName_(name.data), a, b);
}

// `[[Class alloc] init]`.
objc_make :: ($class_name: string) -> *void {
    return objc_msg(objc_msg(objc_class(class_name), "alloc", *void), "init", *void);
}

// An autoreleased NSString with a copy of `s` (UTF-8).
ns_string :: (s: string) -> *void {
    o := objc_msg(objc_class("NSString"), "alloc", *void);
    o = objc_msg(o, "initWithBytes:length:encoding:", *void, s.data, cast(u64) s.count, cast(u64) 4 /* NSUTF8StringEncoding */);
    return objc_msg(o, "autorelease", *void);
}

// An NSString's text, in temporary storage ("" for nil).
from_ns_string :: (o: *void) -> string {
    if !o  return "";
    c := objc_msg(o, "UTF8String", *u8);
    if !c  return "";
    return copy_temporary_string(to_string(c));
}

// Makes a subclass of `super_name` named `name`, with the methods added by
// `add` (objc_add_method), and registers it. Returns the class.
objc_define_class :: (name: *u8, $super_name: string, add: (c: *void)) -> *void {
    c := objc_allocateClassPair_(objc_class(super_name), name, 0);
    if !c  return objc_getClass_(name);   // already defined
    add(c);
    objc_registerClassPair_(c);
    return c;
}

// `types` is the method's type encoding ("v@:@": returns void, takes self,
// _cmd and an object).
objc_add_method :: (c: *void, $selector: string, imp: *void, types: *u8) {
    class_addMethod_(c, sel_registerName_(selector.data), imp, types);
}
