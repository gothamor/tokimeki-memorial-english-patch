// Vulkan on Linux: what the launcher's renderer (app/src/render/vulkan.jai)
// and the game's presenter (native/src/render/*_vulkan.jai) share. One
// instance and one device per process: the launcher's, or in play mode the
// game's, which the launcher's Esc window draws with too.
//
// Vulkan is loaded with dlopen (libvulkan.so.1, the loader every distro
// ships with its drivers): a system without it starts and says so instead
// of failing to start. The baseline is Vulkan 1.3, or 1.2 with
// dynamic_rendering and synchronization2 (Mesa 22+, NVIDIA 515+, AMDVLK),
// plus push_descriptor (every desktop driver). robustImageAccess is turned
// on when the device has it, so a texel load outside an image reads 0 as
// in Direct3D and the HLSL needs no change (docs/native-app.md "On Linux").
//
// Every shader comes from the same HLSL as on Windows, compiled to SPIR-V
// at build time (native/shaders.jai, compile_shader_spirv). Their resources
// are in set 0, at fixed bindings (VK_BINDING_*): cbuffer b# at #, texture
// t# at 2 + #, sampler s# at 4 + #. One descriptor set layout serves every
// pipeline, filled with push descriptors when drawing.

VK_BINDING_CBUFFER0 :: 0;
VK_BINDING_CBUFFER1 :: 1;
VK_BINDING_TEXTURE0 :: 2;
VK_BINDING_TEXTURE1 :: 3;
VK_BINDING_SAMPLER0 :: 4;
VK_BINDING_SAMPLER1 :: 5;

Vk_State :: struct {
    library:   *void;
    loaded:    bool;
    instance:  VkInstance;
    api:       u32;          // the device's Vulkan version
    physical:  VkPhysicalDevice;
    device:    VkDevice;
    queue:     VkQueue;
    queue_family: u32;
    memory:    VkPhysicalDeviceMemoryProperties;
    limits:    VkPhysicalDeviceLimits;
    name:      string;
    cpu:       bool;         // llvmpipe (lavapipe): drawn by the CPU
    has_surface:   bool;   // VK_KHR_surface enabled on the instance
    has_swapchain: bool;   // VK_KHR_swapchain enabled on the device
    has_xlib, has_wayland: bool;
    has_present_wait: bool;  // VK_KHR_present_id + present_wait: the pacing's vblank clock (L5)
    robust_images: bool;
    messenger: VkDebugUtilsMessengerEXT;
    set_layout: VkDescriptorSetLayout;
    pipeline_layout: VkPipelineLayout;
    one_shot_pool: VkCommandPool;
    queue_lock: Mutex;       // vkQueueSubmit and vkQueuePresent from more than one thread (the game's presenter and the Esc window are the same thread; one-shot uploads may not be)
    error:     string;       // why the last step failed (heap)
}
vk: Vk_State;

// Which window system the surface will be on (the instance enables its
// extension; the device must be able to present there).
Vk_Window_System :: enum u8 { NONE; XLIB; WAYLAND; }

// Loads libvulkan and makes the instance. `want` is the window system the
// program will present to (NONE: offscreen only, --screenshot).
// `windows`: enable every window system's surface extension the loader has
// (the launcher makes its device before its window).
vk_init_instance :: (want: Vk_Window_System, app_name: string, windows := false) -> bool {
    if vk.instance  return true;
    init(*vk.queue_lock);
    if !vk.loaded {
        for string.["libvulkan.so.1", "libvulkan.so"] {
            vk.library = dlopen(temp_c_string(it), RTLD_NOW | RTLD_LOCAL);
            if vk.library  break;
        }
        if !vk.library  return vk_fail("Vulkan isn't installed (libvulkan.so.1 wasn't found). Install your distribution's Vulkan driver package (Mesa's vulkan drivers, or NVIDIA's).");
        get := cast(PFN_vkGetInstanceProcAddr) dlsym(vk.library, "vkGetInstanceProcAddr");
        if !get  return vk_fail("libvulkan.so.1 has no vkGetInstanceProcAddr");
        vk_load_global(get);
        vk.loaded = true;
    }
    version: u32 = (1 << 22);
    if vkEnumerateInstanceVersion  vkEnumerateInstanceVersion(*version);
    if version < VK_API_VERSION_1_2  return vk_fail(tprint("The Vulkan loader is %.%; 1.2 or later is needed. Please update your graphics drivers.", vk_api_version_major(version), vk_api_version_minor(version)));

    available := instance_extensions();
    extensions: [..] *u8;
    extensions.allocator = temp;
    has :: (name: string) -> bool #expand { return array_find(available, name); }
    vk.has_xlib = has("VK_KHR_xlib_surface");
    vk.has_wayland = has("VK_KHR_wayland_surface");
    if want != .NONE || windows {
        if !has("VK_KHR_surface")  return vk_fail("The Vulkan driver can't draw into windows (no VK_KHR_surface).");
        array_add(*extensions, "VK_KHR_surface".data);
        vk.has_surface = true;
        if want == .XLIB && !vk.has_xlib  return vk_fail("The Vulkan driver can't draw into X11 windows (no VK_KHR_xlib_surface).");
        if want == .WAYLAND && !vk.has_wayland  return vk_fail("The Vulkan driver can't draw into Wayland windows (no VK_KHR_wayland_surface).");
        if vk.has_xlib     array_add(*extensions, "VK_KHR_xlib_surface".data);
        if vk.has_wayland  array_add(*extensions, "VK_KHR_wayland_surface".data);
    }
    layers: [..] *u8;
    layers.allocator = temp;
    validate := vk_validation_wanted();
    if validate {
        if has("VK_EXT_debug_utils") && layer_available("VK_LAYER_KHRONOS_validation") {
            array_add(*extensions, "VK_EXT_debug_utils".data);
            array_add(*layers, "VK_LAYER_KHRONOS_validation".data);
        } else {
            validate = false;
            print("(Vulkan validation asked for, but the Khronos validation layer isn't installed)\n");
        }
    }

    app := VkApplicationInfo.{
        pApplicationName = temp_c_string(app_name), applicationVersion = 1,
        pEngineName = "Tokimeki".data, engineVersion = 1, apiVersion = VK_API_VERSION_1_3,
    };
    info := VkInstanceCreateInfo.{
        pApplicationInfo = *app,
        enabledExtensionCount = cast(u32) extensions.count, ppEnabledExtensionNames = extensions.data,
        enabledLayerCount = cast(u32) layers.count, ppEnabledLayerNames = layers.data,
    };
    result := vkCreateInstance(*info, null, *vk.instance);
    if result != VK_SUCCESS  return vk_fail(tprint("Couldn't start Vulkan (vkCreateInstance: %).", vk_result_name(result)));
    vk_load_instance(vk.instance);
    if validate && vkCreateDebugUtilsMessengerEXT {
        messenger := VkDebugUtilsMessengerCreateInfoEXT.{
            messageSeverity = VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT,
            messageType = VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT,
            pfnUserCallback = cast(*void) validation_message,
        };
        vkCreateDebugUtilsMessengerEXT(vk.instance, *messenger, null, *vk.messenger);
    }
    return true;
}

// Validation (VK_LAYER_KHRONOS_validation, when installed): TOKI_VK_VALIDATE=1.
vk_validation_wanted :: () -> bool {
    v := getenv("TOKI_VK_VALIDATE");
    return v && v[0] == #char "1";
}

// What the device must be able to present to: an Xlib display and visual,
// or a Wayland display (no surface is needed to ask). Both null: offscreen.
Vk_Present_Target :: struct {
    system:  Vk_Window_System;
    display: *void;       // Display* or wl_display*
    visual:  u64;         // X11: the window's visual id
}

// Picks the device and makes it (with a graphics queue that can present to
// `target`). TOKI_VK_DEVICE picks another one: its index in the list
// printed with TOKI_VK_DEVICE=list, or a part of its name.
vk_init_device :: (target: Vk_Present_Target) -> bool {
    if vk.device  return true;
    count: u32;
    vkEnumeratePhysicalDevices(vk.instance, *count, null);
    if !count  return vk_fail("No Vulkan device was found. Please make sure your graphics drivers are installed.");
    devices := NewArray(count, VkPhysicalDevice,, temp);
    vkEnumeratePhysicalDevices(vk.instance, *count, devices.data);

    Candidate :: struct { physical: VkPhysicalDevice; family: u32; props: VkPhysicalDeviceProperties; problem: string; }
    candidates: [..] Candidate;
    candidates.allocator = temp;
    for devices {
        c: Candidate;
        c.physical = it;
        vkGetPhysicalDeviceProperties(it, *c.props);
        c.family, c.problem = check_device(it, *c.props, target);
        array_add(*candidates, c);
    }
    choice := getenv("TOKI_VK_DEVICE");
    if choice && to_string(choice) == "list" {
        for candidates  print("Vulkan device %: % (Vulkan %.%)%\n", it_index, to_string(it.props.deviceName.data),
                              vk_api_version_major(it.props.apiVersion), vk_api_version_minor(it.props.apiVersion),
                              ifx it.problem.count then tprint(": can't be used (%)", it.problem) else "");
    }
    picked := -1;
    if choice && to_string(choice) != "list" {
        wanted := to_string(choice);
        index, ok := string_to_int(wanted);
        for candidates {
            if it.problem.count  continue;
            if (ok && index == it_index) || (!ok && contains(to_lower_copy(to_string(it.props.deviceName.data),, temp), to_lower_copy(wanted,, temp))) { picked = it_index; break; }
        }
        if picked < 0  print("TOKI_VK_DEVICE=%: no such usable device; choosing as usual\n", wanted);
    }
    // The loader's order (Mesa's device-select layer puts the one driving
    // the display first), the CPU's llvmpipe only when nothing else works.
    if picked < 0  for candidates  if !it.problem.count && it.props.deviceType != VK_PHYSICAL_DEVICE_TYPE_CPU { picked = it_index; break; }
    if picked < 0  for candidates  if !it.problem.count { picked = it_index; break; }
    if picked < 0 {
        problems: String_Builder;
        problems.allocator = temp;
        for candidates  print_to_builder(*problems, "\n  %: %", to_string(it.props.deviceName.data), it.problem);
        return vk_fail(tprint("No Vulkan device can draw the app (it needs Vulkan 1.3, or 1.2 with dynamic rendering).%\nPlease update your graphics drivers.", builder_to_string(*problems,, temp)));
    }
    c := candidates[picked];
    vk.physical = c.physical;
    vk.queue_family = c.family;
    vk.api = c.props.apiVersion;
    vk.limits = c.props.limits;
    vk.name = copy_string(to_string(c.props.deviceName.data));
    vk.cpu = c.props.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU;
    vkGetPhysicalDeviceMemoryProperties(vk.physical, *vk.memory);

    available := device_extensions(vk.physical);
    has :: (name: string) -> bool #expand { return array_find(available, name); }
    extensions: [..] *u8;
    extensions.allocator = temp;
    // Swapchains whenever this instance can make surfaces: the launcher's
    // device is made before its window, with no window system to check.
    vk.has_swapchain = has("VK_KHR_swapchain") && (target.system != .NONE || vk.has_surface);
    if vk.has_swapchain  array_add(*extensions, "VK_KHR_swapchain".data);
    array_add(*extensions, "VK_KHR_push_descriptor".data);
    core13 := vk.api >= VK_API_VERSION_1_3;
    if !core13 {
        array_add(*extensions, "VK_KHR_dynamic_rendering".data);
        array_add(*extensions, "VK_KHR_synchronization2".data);
    }

    // Features: dynamic rendering and synchronization2 (core or not), and
    // the optional ones when the device has them.
    f13 := VkPhysicalDeviceVulkan13Features.{};
    dr := VkPhysicalDeviceDynamicRenderingFeatures.{};
    s2 := VkPhysicalDeviceSynchronization2Features.{};
    robust := VkPhysicalDeviceImageRobustnessFeatures.{};
    present_id := VkPhysicalDevicePresentIdFeaturesKHR.{};
    present_wait := VkPhysicalDevicePresentWaitFeaturesKHR.{};
    query := VkPhysicalDeviceFeatures2.{};
    chain: *void = null;
    link :: (s: *$T) #expand { s.pNext = chain; chain = s; }
    if core13  link(*f13);
    else {
        link(*dr); link(*s2);
        if has("VK_EXT_image_robustness")  link(*robust);
    }
    wants_present_wait := target.system != .NONE && has("VK_KHR_present_id") && has("VK_KHR_present_wait");
    if wants_present_wait { link(*present_id); link(*present_wait); }
    query.pNext = chain;
    vkGetPhysicalDeviceFeatures2(vk.physical, *query);

    enabled := VkPhysicalDeviceFeatures2.{};
    chain = null;
    if core13 {
        e := VkPhysicalDeviceVulkan13Features.{dynamicRendering = VK_TRUE, synchronization2 = VK_TRUE, robustImageAccess = f13.robustImageAccess};
        vk.robust_images = f13.robustImageAccess != 0;
        f13 = e;
        f13.pNext = null;
        link(*f13);
    } else {
        dr = .{dynamicRendering = VK_TRUE};
        s2 = .{synchronization2 = VK_TRUE};
        link(*dr); link(*s2);
        if has("VK_EXT_image_robustness") && robust.robustImageAccess {
            array_add(*extensions, "VK_EXT_image_robustness".data);
            robust = .{robustImageAccess = VK_TRUE};
            link(*robust);
            vk.robust_images = true;
        }
    }
    if wants_present_wait && present_id.presentId && present_wait.presentWait {
        array_add(*extensions, "VK_KHR_present_id".data);
        array_add(*extensions, "VK_KHR_present_wait".data);
        present_id = .{presentId = VK_TRUE};
        present_wait = .{presentWait = VK_TRUE};
        link(*present_id); link(*present_wait);
        vk.has_present_wait = true;
    }
    enabled.pNext = chain;

    priority: float32 = 1;
    queue_info := VkDeviceQueueCreateInfo.{queueFamilyIndex = vk.queue_family, queueCount = 1, pQueuePriorities = *priority};
    info := VkDeviceCreateInfo.{
        pNext = *enabled,
        queueCreateInfoCount = 1, pQueueCreateInfos = *queue_info,
        enabledExtensionCount = cast(u32) extensions.count, ppEnabledExtensionNames = extensions.data,
    };
    result := vkCreateDevice(vk.physical, *info, null, *vk.device);
    if result != VK_SUCCESS  return vk_fail(tprint("Couldn't start the Vulkan device % (vkCreateDevice: %).", vk.name, vk_result_name(result)));
    vk_load_device(vk.device);
    vkGetDeviceQueue(vk.device, vk.queue_family, 0, *vk.queue);
    if !vkCmdBeginRendering || !vkCmdPipelineBarrier2 || !vkCmdPushDescriptorSetKHR  return vk_fail("The Vulkan device is missing functions it said it had.");

    // The one layout every pipeline uses (VK_BINDING_*), filled by push descriptors.
    bindings := VkDescriptorSetLayoutBinding.[
        .{binding = VK_BINDING_CBUFFER0, descriptorType = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, descriptorCount = 1, stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT},
        .{binding = VK_BINDING_CBUFFER1, descriptorType = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, descriptorCount = 1, stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT},
        .{binding = VK_BINDING_TEXTURE0, descriptorType = VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, descriptorCount = 1, stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT},
        .{binding = VK_BINDING_TEXTURE1, descriptorType = VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, descriptorCount = 1, stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT},
        .{binding = VK_BINDING_SAMPLER0, descriptorType = VK_DESCRIPTOR_TYPE_SAMPLER, descriptorCount = 1, stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT},
        .{binding = VK_BINDING_SAMPLER1, descriptorType = VK_DESCRIPTOR_TYPE_SAMPLER, descriptorCount = 1, stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT},
    ];
    layout_info := VkDescriptorSetLayoutCreateInfo.{
        flags = VK_DESCRIPTOR_SET_LAYOUT_CREATE_PUSH_DESCRIPTOR_BIT_KHR,
        bindingCount = bindings.count, pBindings = bindings.data,
    };
    if vkCreateDescriptorSetLayout(vk.device, *layout_info, null, *vk.set_layout) != VK_SUCCESS  return vk_fail("Couldn't make the descriptor layout");
    pipeline_layout_info := VkPipelineLayoutCreateInfo.{setLayoutCount = 1, pSetLayouts = *vk.set_layout};
    if vkCreatePipelineLayout(vk.device, *pipeline_layout_info, null, *vk.pipeline_layout) != VK_SUCCESS  return vk_fail("Couldn't make the pipeline layout");
    pool_info := VkCommandPoolCreateInfo.{flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, queueFamilyIndex = vk.queue_family};
    if vkCreateCommandPool(vk.device, *pool_info, null, *vk.one_shot_pool) != VK_SUCCESS  return vk_fail("Couldn't make a command pool");
    print("Vulkan: % (Vulkan %.%%)\n", vk.name, vk_api_version_major(vk.api), vk_api_version_minor(vk.api), ifx vk.cpu then ", drawn by the CPU" else "");
    return true;
}

// The device and what vk_init_device made with it (the caller destroyed
// its own objects first). The instance stays.
vk_destroy_device :: () {
    if !vk.device  return;
    vkDeviceWaitIdle(vk.device);
    if vk.one_shot_pool    vkDestroyCommandPool(vk.device, vk.one_shot_pool, null);
    if vk.pipeline_layout  vkDestroyPipelineLayout(vk.device, vk.pipeline_layout, null);
    if vk.set_layout       vkDestroyDescriptorSetLayout(vk.device, vk.set_layout, null);
    vkDestroyDevice(vk.device, null);
    vk.device, vk.queue, vk.physical = null, null, null;
    vk.one_shot_pool, vk.pipeline_layout, vk.set_layout = 0, 0, 0;
    vk.has_present_wait = false;
    vk.robust_images = false;
}

// Why the last vk_* step failed ("" if none).
vk_error :: () -> string { return vk.error; }

vk_fail :: (message: string) -> bool {
    free(vk.error);
    vk.error = copy_string(message);
    log_error("%", message);
    return false;
}

vk_check :: (result: VkResult, what: string, loc := #caller_location) -> bool {
    if result == VK_SUCCESS  return true;
    log_error("Vulkan: % failed: % (%:%)", what, vk_result_name(result), loc.fully_pathed_filename, loc.line_number);
    return false;
}

vk_result_name :: (r: VkResult) -> string {
    if r == {
      case VK_SUCCESS;                      return "VK_SUCCESS";
      case VK_NOT_READY;                    return "VK_NOT_READY";
      case VK_TIMEOUT;                      return "VK_TIMEOUT";
      case VK_SUBOPTIMAL_KHR;               return "VK_SUBOPTIMAL_KHR";
      case VK_ERROR_OUT_OF_HOST_MEMORY;     return "VK_ERROR_OUT_OF_HOST_MEMORY";
      case VK_ERROR_OUT_OF_DEVICE_MEMORY;   return "VK_ERROR_OUT_OF_DEVICE_MEMORY";
      case VK_ERROR_INITIALIZATION_FAILED;  return "VK_ERROR_INITIALIZATION_FAILED";
      case VK_ERROR_DEVICE_LOST;            return "VK_ERROR_DEVICE_LOST";
      case VK_ERROR_LAYER_NOT_PRESENT;      return "VK_ERROR_LAYER_NOT_PRESENT";
      case VK_ERROR_EXTENSION_NOT_PRESENT;  return "VK_ERROR_EXTENSION_NOT_PRESENT";
      case VK_ERROR_FEATURE_NOT_PRESENT;    return "VK_ERROR_FEATURE_NOT_PRESENT";
      case VK_ERROR_INCOMPATIBLE_DRIVER;    return "VK_ERROR_INCOMPATIBLE_DRIVER";
      case VK_ERROR_SURFACE_LOST_KHR;       return "VK_ERROR_SURFACE_LOST_KHR";
      case VK_ERROR_OUT_OF_DATE_KHR;        return "VK_ERROR_OUT_OF_DATE_KHR";
      case VK_ERROR_NATIVE_WINDOW_IN_USE_KHR; return "VK_ERROR_NATIVE_WINDOW_IN_USE_KHR";
    }
    return tprint("VkResult %", r);
}

// --- Memory, buffers, images ---

vk_memory_type :: (type_bits: u32, wanted: VkMemoryPropertyFlags) -> u32, ok: bool {
    for i: 0..vk.memory.memoryTypeCount - 1 {
        if !(type_bits & (1 << i))  continue;
        if (vk.memory.memoryTypes[i].propertyFlags & wanted) == wanted  return i, true;
    }
    return 0, false;
}

Vk_Buffer :: struct {
    buffer: VkBuffer;
    memory: VkDeviceMemory;
    size:   s64;
    mapped: *u8;     // host-visible buffers stay mapped
}

// A buffer; `host` makes it host-visible and coherent, and maps it.
vk_buffer_create :: (size: s64, usage: VkBufferUsageFlags, host := true) -> Vk_Buffer, ok: bool {
    b: Vk_Buffer;
    b.size = size;
    info := VkBufferCreateInfo.{size = cast(u64) size, usage = usage, sharingMode = VK_SHARING_MODE_EXCLUSIVE};
    if !vk_check(vkCreateBuffer(vk.device, *info, null, *b.buffer), "vkCreateBuffer")  return b, false;
    req: VkMemoryRequirements;
    vkGetBufferMemoryRequirements(vk.device, b.buffer, *req);
    props := ifx host then cast(u32) (VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) else cast(u32) VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;
    type, found := vk_memory_type(req.memoryTypeBits, props);
    if !found { vkDestroyBuffer(vk.device, b.buffer, null); b.buffer = 0; return b, false; }
    alloc_info := VkMemoryAllocateInfo.{allocationSize = req.size, memoryTypeIndex = type};
    if !vk_check(vkAllocateMemory(vk.device, *alloc_info, null, *b.memory), "vkAllocateMemory") { vkDestroyBuffer(vk.device, b.buffer, null); b.buffer = 0; return b, false; }
    vkBindBufferMemory(vk.device, b.buffer, b.memory, 0);
    if host {
        p: *void;
        vkMapMemory(vk.device, b.memory, 0, VK_WHOLE_SIZE, 0, *p);
        b.mapped = p;
    }
    return b, true;
}

vk_buffer_destroy :: (b: *Vk_Buffer) {
    if !vk.device  return;
    if b.buffer  vkDestroyBuffer(vk.device, b.buffer, null);
    if b.memory  vkFreeMemory(vk.device, b.memory, null);
    b.* = .{};
}

Vk_Image :: struct {
    image:  VkImage;
    memory: VkDeviceMemory;
    view:   VkImageView;
    w, h:   s64;
    format: VkFormat;
    layout: VkImageLayout;     // as the last recorded use leaves it
}

vk_image_create :: (w: s64, h: s64, format: VkFormat, usage: VkImageUsageFlags) -> Vk_Image, ok: bool {
    img: Vk_Image;
    img.w = w; img.h = h; img.format = format;
    img.layout = VK_IMAGE_LAYOUT_UNDEFINED;
    info := VkImageCreateInfo.{
        imageType = VK_IMAGE_TYPE_2D, format = format,
        extent = .{cast(u32) w, cast(u32) h, 1}, mipLevels = 1, arrayLayers = 1,
        samples = VK_SAMPLE_COUNT_1_BIT, tiling = VK_IMAGE_TILING_OPTIMAL,
        usage = usage, sharingMode = VK_SHARING_MODE_EXCLUSIVE, initialLayout = VK_IMAGE_LAYOUT_UNDEFINED,
    };
    if !vk_check(vkCreateImage(vk.device, *info, null, *img.image), "vkCreateImage")  return img, false;
    req: VkMemoryRequirements;
    vkGetImageMemoryRequirements(vk.device, img.image, *req);
    type, found := vk_memory_type(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    if !found  type, found = vk_memory_type(req.memoryTypeBits, 0);
    alloc_info := VkMemoryAllocateInfo.{allocationSize = req.size, memoryTypeIndex = type};
    if !found || !vk_check(vkAllocateMemory(vk.device, *alloc_info, null, *img.memory), "vkAllocateMemory") {
        vkDestroyImage(vk.device, img.image, null);
        return .{}, false;
    }
    vkBindImageMemory(vk.device, img.image, img.memory, 0);
    img.view = vk_image_view(img.image, format);
    return img, img.view != 0;
}

vk_image_view :: (image: VkImage, format: VkFormat) -> VkImageView {
    info := VkImageViewCreateInfo.{
        image = image, viewType = VK_IMAGE_VIEW_TYPE_2D, format = format,
        subresourceRange = .{aspectMask = VK_IMAGE_ASPECT_COLOR_BIT, levelCount = 1, layerCount = 1},
    };
    view: VkImageView;
    if !vk_check(vkCreateImageView(vk.device, *info, null, *view), "vkCreateImageView")  return 0;
    return view;
}

vk_image_destroy :: (img: *Vk_Image) {
    if !vk.device  return;
    if img.view   vkDestroyImageView(vk.device, img.view, null);
    if img.image  vkDestroyImage(vk.device, img.image, null);
    if img.memory vkFreeMemory(vk.device, img.memory, null);
    img.* = .{};
}

// A layout change (and the barrier that goes with it) for `img`, from its
// last layout. The stages and accesses are those of how this app uses
// images: drawn into (COLOR_ATTACHMENT), sampled by fragment shaders
// (SHADER_READ_ONLY), copied (TRANSFER), presented.
vk_transition :: (cmd: VkCommandBuffer, img: *Vk_Image, to: VkImageLayout) {
    if img.layout == to  return;
    vk_barrier(cmd, img.image, img.layout, to);
    img.layout = to;
}

vk_barrier :: (cmd: VkCommandBuffer, image: VkImage, from: VkImageLayout, to: VkImageLayout) {
    stage_access :: (layout: VkImageLayout, is_source: bool) -> VkPipelineStageFlags2, VkAccessFlags2 {
        if layout == {
          // (From UNDEFINED: a swapchain image's acquire semaphore waits at
          // color output, so the transition must come after that stage.)
          case VK_IMAGE_LAYOUT_UNDEFINED;                return VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT, 0;
          case VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL; return VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT, VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_2_COLOR_ATTACHMENT_READ_BIT;
          case VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL; return VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT, VK_ACCESS_2_SHADER_SAMPLED_READ_BIT;
          case VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;     return VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT, VK_ACCESS_2_TRANSFER_WRITE_BIT;
          case VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;     return VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT, VK_ACCESS_2_TRANSFER_READ_BIT;
          case VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
            // The swapchain image: the acquire semaphore waits at color output.
            return ifx is_source then VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT else VK_PIPELINE_STAGE_2_BOTTOM_OF_PIPE_BIT, 0;
        }
        return VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT;
    }
    src_stage, src_access := stage_access(from, true);
    dst_stage, dst_access := stage_access(to, false);
    barrier := VkImageMemoryBarrier2.{
        srcStageMask = src_stage, srcAccessMask = src_access,
        dstStageMask = dst_stage, dstAccessMask = dst_access,
        oldLayout = from, newLayout = to,
        srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        image = image,
        subresourceRange = .{aspectMask = VK_IMAGE_ASPECT_COLOR_BIT, levelCount = 1, layerCount = 1},
    };
    dep := VkDependencyInfo.{imageMemoryBarrierCount = 1, pImageMemoryBarriers = *barrier};
    vkCmdPipelineBarrier2(cmd, *dep);
}

// --- One-shot work (uploads, readbacks): recorded, submitted, waited for ---

vk_one_shot_begin :: () -> VkCommandBuffer {
    cmd: VkCommandBuffer;
    alloc := VkCommandBufferAllocateInfo.{commandPool = vk.one_shot_pool, level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, commandBufferCount = 1};
    if !vk_check(vkAllocateCommandBuffers(vk.device, *alloc, *cmd), "vkAllocateCommandBuffers")  return null;
    begin := VkCommandBufferBeginInfo.{flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
    vkBeginCommandBuffer(cmd, *begin);
    return cmd;
}

vk_one_shot_end :: (cmd: VkCommandBuffer) -> bool {
    if !cmd  return false;
    vkEndCommandBuffer(cmd);
    fence: VkFence;
    fence_info := VkFenceCreateInfo.{};
    vkCreateFence(vk.device, *fence_info, null, *fence);
    submit := VkSubmitInfo.{commandBufferCount = 1, pCommandBuffers = *cmd};
    lock(*vk.queue_lock);
    result := vkQueueSubmit(vk.queue, 1, *submit, fence);
    unlock(*vk.queue_lock);
    ok := vk_check(result, "vkQueueSubmit");
    if ok  ok = vk_check(vkWaitForFences(vk.device, 1, *fence, VK_TRUE, 5_000_000_000), "vkWaitForFences");
    vkDestroyFence(vk.device, fence, null);
    vkFreeCommandBuffers(vk.device, vk.one_shot_pool, 1, *cmd);
    return ok;
}

// --- Work submitted without waiting (the launcher's CRT preview: its
// passes go ahead of the frame that shows them; the queue's order and the
// images' barriers keep them in turn) ---

Vk_Async :: struct {
    device:  VkDevice;   // made on (another device: made again)
    pool:    VkCommandPool;
    cmds:    [4] VkCommandBuffer;
    fences:  [4] VkFence;
    used:    [4] bool;
    next:    s64;
}

// A command buffer to record into, once the one used four submits ago is
// done (null if that takes over a second).
vk_async_begin :: (a: *Vk_Async) -> VkCommandBuffer {
    if !vk.device  return null;
    if a.device != vk.device {
        a.* = .{};   // (the old device's objects went with it)
        pool_info := VkCommandPoolCreateInfo.{flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, queueFamilyIndex = vk.queue_family};
        if !vk_check(vkCreateCommandPool(vk.device, *pool_info, null, *a.pool), "vkCreateCommandPool")  return null;
        alloc := VkCommandBufferAllocateInfo.{commandPool = a.pool, level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, commandBufferCount = a.cmds.count};
        if !vk_check(vkAllocateCommandBuffers(vk.device, *alloc, a.cmds.data), "vkAllocateCommandBuffers")  return null;
        for * a.fences {
            fence_info := VkFenceCreateInfo.{};
            vkCreateFence(vk.device, *fence_info, null, it);
        }
        a.device = vk.device;
    }
    i := a.next;
    if a.used[i] {
        if vkWaitForFences(vk.device, 1, *a.fences[i], VK_TRUE, 1_000_000_000) != VK_SUCCESS  return null;
        a.used[i] = false;
    }
    vkResetFences(vk.device, 1, *a.fences[i]);
    vkResetCommandBuffer(a.cmds[i], 0);
    begin := VkCommandBufferBeginInfo.{flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
    vkBeginCommandBuffer(a.cmds[i], *begin);
    return a.cmds[i];
}

vk_async_submit :: (a: *Vk_Async, cmd: VkCommandBuffer) -> bool {
    i := a.next;
    if cmd != a.cmds[i]  return false;
    vkEndCommandBuffer(cmd);
    submit := VkSubmitInfo.{commandBufferCount = 1, pCommandBuffers = *cmd};
    lock(*vk.queue_lock);
    result := vkQueueSubmit(vk.queue, 1, *submit, a.fences[i]);
    unlock(*vk.queue_lock);
    if !vk_check(result, "vkQueueSubmit")  return false;
    a.used[i] = true;
    a.next = (i + 1) % a.cmds.count;
    return true;
}

// Copies w*h pixels (bytes_per_pixel each, rows `pitch` bytes apart) into
// (x, y) of `img`, which ends up SHADER_READ_ONLY.
vk_upload :: (img: *Vk_Image, x: s64, y: s64, w: s64, h: s64, pixels: *void, pitch: s64, bytes_per_pixel: s64) -> bool {
    row := w * bytes_per_pixel;
    staging, ok := vk_buffer_create(row * h, VK_BUFFER_USAGE_TRANSFER_SRC_BIT);
    if !ok  return false;
    defer vk_buffer_destroy(*staging);
    for r: 0..h - 1  memcpy(staging.mapped + r * row, cast(*u8) pixels + r * pitch, row);
    cmd := vk_one_shot_begin();
    if !cmd  return false;
    vk_transition(cmd, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
    region := VkBufferImageCopy.{
        imageSubresource = .{aspectMask = VK_IMAGE_ASPECT_COLOR_BIT, layerCount = 1},
        imageOffset = .{cast(s32) x, cast(s32) y, 0}, imageExtent = .{cast(u32) w, cast(u32) h, 1},
    };
    vkCmdCopyBufferToImage(cmd, staging.buffer, img.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, *region);
    vk_transition(cmd, img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    return vk_one_shot_end(cmd);
}

// An image's pixels (4 bytes each), read back; it ends up as it was.
vk_read_image :: (img: *Vk_Image) -> [] u8 {
    size := img.w * img.h * 4;
    staging, ok := vk_buffer_create(size, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    if !ok  return .[];
    defer vk_buffer_destroy(*staging);
    cmd := vk_one_shot_begin();
    if !cmd  return .[];
    before := img.layout;
    vk_transition(cmd, img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
    region := VkBufferImageCopy.{
        imageSubresource = .{aspectMask = VK_IMAGE_ASPECT_COLOR_BIT, layerCount = 1},
        imageExtent = .{cast(u32) img.w, cast(u32) img.h, 1},
    };
    vkCmdCopyImageToBuffer(cmd, img.image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, staging.buffer, 1, *region);
    if before != VK_IMAGE_LAYOUT_UNDEFINED  vk_transition(cmd, img, before);
    if !vk_one_shot_end(cmd)  return .[];
    pixels := NewArray(size, u8);
    memcpy(pixels.data, staging.mapped, size);
    return pixels;
}

// --- Shaders and pipelines ---

// A shader module from embedded SPIR-V (copied: pCode must be 4-byte aligned).
vk_shader :: (spirv: string) -> VkShaderModule {
    if spirv.count < 4 || spirv.count % 4 { log_error("Vulkan: a shader's SPIR-V is missing or damaged (% bytes)", spirv.count); return 0; }
    words := NewArray(spirv.count / 4, u32,, temp);
    memcpy(words.data, spirv.data, spirv.count);
    info := VkShaderModuleCreateInfo.{codeSize = cast(u64) spirv.count, pCode = words.data};
    module: VkShaderModule;
    if !vk_check(vkCreateShaderModule(vk.device, *info, null, *module), "vkCreateShaderModule")  return 0;
    return module;
}

Vk_Blend :: enum u8 { NONE; PREMULTIPLIED; ADD; }

Vk_Pipeline_Desc :: struct {
    vs, ps:  VkShaderModule;
    ps_entry := "ps_main";
    vs_entry := "vs_main";
    format:  VkFormat;
    blend:   Vk_Blend;
    // Per-instance data read as float4s (locations 0..n-1), or per-vertex
    // attributes (VERTEX rate), or none (positions from the vertex index).
    attributes: [] Vk_Attribute;
    stride:  u32;
    per_instance: bool;
    topology: VkPrimitiveTopology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP;
}

Vk_Attribute :: struct { format: VkFormat; offset: u32; }

// A graphics pipeline for dynamic rendering into one `format` target, with
// the shared layout, dynamic viewport and scissor, no culling (Direct3D's
// default rasterizer state culls back faces; these quads are drawn both
// ways round: the viewport is flipped to keep Direct3D's clip space).
vk_pipeline :: (d: Vk_Pipeline_Desc) -> VkPipeline {
    stages := VkPipelineShaderStageCreateInfo.[
        .{stage = VK_SHADER_STAGE_VERTEX_BIT, module = d.vs, pName = temp_c_string(d.vs_entry)},
        .{stage = VK_SHADER_STAGE_FRAGMENT_BIT, module = d.ps, pName = temp_c_string(d.ps_entry)},
    ];
    binding := VkVertexInputBindingDescription.{binding = 0, stride = d.stride,
                                                inputRate = ifx d.per_instance then VK_VERTEX_INPUT_RATE_INSTANCE else VK_VERTEX_INPUT_RATE_VERTEX};
    attributes := NewArray(d.attributes.count, VkVertexInputAttributeDescription,, temp);
    for d.attributes  attributes[it_index] = .{location = cast(u32) it_index, binding = 0, format = it.format, offset = it.offset};
    vertex_input := VkPipelineVertexInputStateCreateInfo.{};
    if d.attributes.count {
        vertex_input.vertexBindingDescriptionCount = 1;
        vertex_input.pVertexBindingDescriptions = *binding;
        vertex_input.vertexAttributeDescriptionCount = cast(u32) attributes.count;
        vertex_input.pVertexAttributeDescriptions = attributes.data;
    }
    assembly := VkPipelineInputAssemblyStateCreateInfo.{topology = d.topology};
    viewport := VkPipelineViewportStateCreateInfo.{viewportCount = 1, scissorCount = 1};
    raster := VkPipelineRasterizationStateCreateInfo.{polygonMode = VK_POLYGON_MODE_FILL, cullMode = VK_CULL_MODE_NONE, frontFace = VK_FRONT_FACE_CLOCKWISE, lineWidth = 1};
    multisample := VkPipelineMultisampleStateCreateInfo.{rasterizationSamples = VK_SAMPLE_COUNT_1_BIT};
    attachment := VkPipelineColorBlendAttachmentState.{colorWriteMask = 0xF};
    if d.blend == .PREMULTIPLIED {
        attachment.blendEnable = VK_TRUE;
        attachment.srcColorBlendFactor = VK_BLEND_FACTOR_ONE;
        attachment.dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
        attachment.colorBlendOp = VK_BLEND_OP_ADD;
        attachment.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
        attachment.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
        attachment.alphaBlendOp = VK_BLEND_OP_ADD;
    } else if d.blend == .ADD {
        attachment.blendEnable = VK_TRUE;
        attachment.srcColorBlendFactor = VK_BLEND_FACTOR_ONE;
        attachment.dstColorBlendFactor = VK_BLEND_FACTOR_ONE;
        attachment.colorBlendOp = VK_BLEND_OP_ADD;
        attachment.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
        attachment.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE;
        attachment.alphaBlendOp = VK_BLEND_OP_ADD;
    }
    blend := VkPipelineColorBlendStateCreateInfo.{attachmentCount = 1, pAttachments = *attachment};
    dynamic_states := VkDynamicState.[VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR];
    dynamic := VkPipelineDynamicStateCreateInfo.{dynamicStateCount = dynamic_states.count, pDynamicStates = dynamic_states.data};
    format := d.format;
    rendering := VkPipelineRenderingCreateInfo.{colorAttachmentCount = 1, pColorAttachmentFormats = *format};
    info := VkGraphicsPipelineCreateInfo.{
        pNext = *rendering,
        stageCount = stages.count, pStages = stages.data,
        pVertexInputState = *vertex_input, pInputAssemblyState = *assembly,
        pViewportState = *viewport, pRasterizationState = *raster, pMultisampleState = *multisample,
        pColorBlendState = *blend, pDynamicState = *dynamic,
        layout = vk.pipeline_layout,
    };
    pipeline: VkPipeline;
    if !vk_check(vkCreateGraphicsPipelines(vk.device, 0, 1, *info, null, *pipeline), "vkCreateGraphicsPipelines")  return 0;
    return pipeline;
}

// Samplers: linear or point, clamped to the edge, or black outside
// (Direct3D's border colour 0).
Vk_Filter :: enum u8 { LINEAR; POINT; LINEAR_BLACK_BORDER; POINT_BLACK_BORDER; }

vk_sampler :: (kind: Vk_Filter) -> VkSampler {
    linear := kind == .LINEAR || kind == .LINEAR_BLACK_BORDER;
    border := kind == .LINEAR_BLACK_BORDER || kind == .POINT_BLACK_BORDER;
    address := ifx border then VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER else VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    info := VkSamplerCreateInfo.{
        magFilter = ifx linear then VK_FILTER_LINEAR else VK_FILTER_NEAREST,
        minFilter = ifx linear then VK_FILTER_LINEAR else VK_FILTER_NEAREST,
        mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST,
        addressModeU = address, addressModeV = address, addressModeW = address,
        maxLod = 0, borderColor = VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK,
    };
    sampler: VkSampler;
    if !vk_check(vkCreateSampler(vk.device, *info, null, *sampler), "vkCreateSampler")  return 0;
    return sampler;
}

// The resources of one draw, pushed into set 0 (VK_BINDING_*). Unused ones
// stay 0/empty and aren't written.
Vk_Bindings :: struct {
    cbuffer0: VkBuffer; cbuffer0_offset: u64; cbuffer0_size: u64;
    cbuffer1: VkBuffer; cbuffer1_offset: u64; cbuffer1_size: u64;
    texture0: VkImageView;
    texture1: VkImageView;
    sampler0: VkSampler;
    sampler1: VkSampler;
}

vk_push_bindings :: (cmd: VkCommandBuffer, b: Vk_Bindings) {
    writes: [6] VkWriteDescriptorSet;
    buffers: [2] VkDescriptorBufferInfo;
    images: [4] VkDescriptorImageInfo;
    n := 0;
    buffer :: (binding: u32, which: s64, buf: VkBuffer, offset: u64, size: u64) #expand {
        if !buf  return;
        buffers[which] = .{buffer = buf, offset = offset, range = size};
        writes[n] = .{dstBinding = binding, descriptorCount = 1, descriptorType = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, pBufferInfo = *buffers[which]};
        n += 1;
    }
    image :: (binding: u32, which: s64, view: VkImageView) #expand {
        if !view  return;
        images[which] = .{imageView = view, imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
        writes[n] = .{dstBinding = binding, descriptorCount = 1, descriptorType = VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, pImageInfo = *images[which]};
        n += 1;
    }
    sampler :: (binding: u32, which: s64, s: VkSampler) #expand {
        if !s  return;
        images[which] = .{sampler = s};
        writes[n] = .{dstBinding = binding, descriptorCount = 1, descriptorType = VK_DESCRIPTOR_TYPE_SAMPLER, pImageInfo = *images[which]};
        n += 1;
    }
    buffer(VK_BINDING_CBUFFER0, 0, b.cbuffer0, b.cbuffer0_offset, b.cbuffer0_size);
    buffer(VK_BINDING_CBUFFER1, 1, b.cbuffer1, b.cbuffer1_offset, b.cbuffer1_size);
    image(VK_BINDING_TEXTURE0, 0, b.texture0);
    image(VK_BINDING_TEXTURE1, 1, b.texture1);
    sampler(VK_BINDING_SAMPLER0, 2, b.sampler0);
    sampler(VK_BINDING_SAMPLER1, 3, b.sampler1);
    if n  vkCmdPushDescriptorSetKHR(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, vk.pipeline_layout, 0, cast(u32) n, writes.data);
}

// Starts drawing into `view` (w*h): cleared to `clear` or loaded, with the
// viewport flipped to Direct3D's clip space (y up) and the scissor the
// whole target.
vk_begin_drawing :: (cmd: VkCommandBuffer, view: VkImageView, w: s64, h: s64, clear: bool, color := float32.[0, 0, 0, 1]) {
    attachment := VkRenderingAttachmentInfo.{
        imageView = view, imageLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        loadOp = ifx clear then VK_ATTACHMENT_LOAD_OP_CLEAR else VK_ATTACHMENT_LOAD_OP_LOAD,
        storeOp = VK_ATTACHMENT_STORE_OP_STORE,
    };
    attachment.clearValue.color.float32_ = color;
    info := VkRenderingInfo.{
        renderArea = .{extent = .{cast(u32) w, cast(u32) h}}, layerCount = 1,
        colorAttachmentCount = 1, pColorAttachments = *attachment,
    };
    vkCmdBeginRendering(cmd, *info);
    vk_viewport(cmd, 0, 0, cast(float) w, cast(float) h);
}

// A viewport (and the scissor that matches it) in target pixels from the
// top left, flipped as vk_begin_drawing's.
vk_viewport :: (cmd: VkCommandBuffer, x: float, y: float, w: float, h: float) {
    viewport := VkViewport.{x = x, y = y + h, width = w, height = -h, minDepth = 0, maxDepth = 1};
    vkCmdSetViewport(cmd, 0, 1, *viewport);
    scissor := VkRect2D.{offset = .{cast(s32) max(x, 0), cast(s32) max(y, 0)}, extent = .{cast(u32) max(w, 1), cast(u32) max(h, 1)}};
    vkCmdSetScissor(cmd, 0, 1, *scissor);
}

// --- Swapchains ---

Vk_Swapchain :: struct {
    surface:   VkSurfaceKHR;
    swapchain: VkSwapchainKHR;
    format:    VkFormat;
    w, h:      s64;
    vsync:     bool;       // FIFO; else MAILBOX or IMMEDIATE when the device has one
    images:    [..] VkImage;
    views:     [..] VkImageView;
    layouts:   [..] VkImageLayout;
    rendered:  [..] VkSemaphore;   // per image: drawing done, the present waits on it
    out_of_date: bool;
    present_id: u64;       // VK_KHR_present_id: the last one given
}

vk_surface_xlib :: (display: *void, window: u64) -> VkSurfaceKHR {
    info := VkXlibSurfaceCreateInfoKHR.{dpy = display, window = window};
    surface: VkSurfaceKHR;
    if !vkCreateXlibSurfaceKHR || !vk_check(vkCreateXlibSurfaceKHR(vk.instance, *info, null, *surface), "vkCreateXlibSurfaceKHR")  return 0;
    return surface;
}

vk_surface_wayland :: (display: *void, surface_wl: *void) -> VkSurfaceKHR {
    info := VkWaylandSurfaceCreateInfoKHR.{display = display, surface = surface_wl};
    surface: VkSurfaceKHR;
    if !vkCreateWaylandSurfaceKHR || !vk_check(vkCreateWaylandSurfaceKHR(vk.instance, *info, null, *surface), "vkCreateWaylandSurfaceKHR")  return 0;
    return surface;
}

// (Re)makes the swapchain at w*h (the surface's own size wins when it has
// one: X11's; Wayland's is whatever is asked). Two images: the lowest
// latency, as the other systems' presenters (frame latency 1).
vk_swapchain_build :: (s: *Vk_Swapchain, w: s64, h: s64, vsync: bool) -> bool {
    if !s.surface  return false;
    supported: VkBool32;
    vkGetPhysicalDeviceSurfaceSupportKHR(vk.physical, vk.queue_family, s.surface, *supported);
    if !supported  return vk_fail("The Vulkan device can't present to this window.");
    caps: VkSurfaceCapabilitiesKHR;
    if !vk_check(vkGetPhysicalDeviceSurfaceCapabilitiesKHR(vk.physical, s.surface, *caps), "vkGetPhysicalDeviceSurfaceCapabilitiesKHR")  return false;
    extent := caps.currentExtent;
    if extent.width == 0xFFFF_FFFF {
        extent.width = cast(u32) clamp(w, caps.minImageExtent.width, caps.maxImageExtent.width);
        extent.height = cast(u32) clamp(h, caps.minImageExtent.height, caps.maxImageExtent.height);
    }
    if extent.width == 0 || extent.height == 0  return false;   // minimized

    if !s.format {
        count: u32;
        vkGetPhysicalDeviceSurfaceFormatsKHR(vk.physical, s.surface, *count, null);
        formats := NewArray(count, VkSurfaceFormatKHR,, temp);
        vkGetPhysicalDeviceSurfaceFormatsKHR(vk.physical, s.surface, *count, formats.data);
        // BGRA8 UNORM in sRGB space, as Windows' swap chain: the shaders
        // write sRGB values themselves.
        s.format = VK_FORMAT_UNDEFINED;
        for formats  if it.format == VK_FORMAT_B8G8R8A8_UNORM && it.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR { s.format = it.format; break; }
        if !s.format  for formats  if it.format == VK_FORMAT_R8G8B8A8_UNORM && it.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR { s.format = it.format; break; }
        if !s.format  return vk_fail("The window takes no 8-bit RGBA format.");
    }
    mode := VK_PRESENT_MODE_FIFO_KHR;
    if !vsync {
        count: u32;
        vkGetPhysicalDeviceSurfacePresentModesKHR(vk.physical, s.surface, *count, null);
        modes := NewArray(count, VkPresentModeKHR,, temp);
        vkGetPhysicalDeviceSurfacePresentModesKHR(vk.physical, s.surface, *count, modes.data);
        if array_find(modes, VK_PRESENT_MODE_MAILBOX_KHR)        mode = VK_PRESENT_MODE_MAILBOX_KHR;
        else if array_find(modes, VK_PRESENT_MODE_IMMEDIATE_KHR) mode = VK_PRESENT_MODE_IMMEDIATE_KHR;
    }
    image_count := max(cast(u32) 2, caps.minImageCount);
    if mode == VK_PRESENT_MODE_MAILBOX_KHR  image_count = max(cast(u32) 3, caps.minImageCount);
    if caps.maxImageCount  image_count = min(image_count, caps.maxImageCount);
    alpha := VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
    if !(caps.supportedCompositeAlpha & alpha)  alpha = VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR;
    old := s.swapchain;
    info := VkSwapchainCreateInfoKHR.{
        surface = s.surface, minImageCount = image_count, imageFormat = s.format,
        imageColorSpace = VK_COLOR_SPACE_SRGB_NONLINEAR_KHR, imageExtent = extent, imageArrayLayers = 1,
        imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT,
        imageSharingMode = VK_SHARING_MODE_EXCLUSIVE,
        preTransform = ifx caps.supportedTransforms & VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR then VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR else caps.currentTransform,
        compositeAlpha = alpha, presentMode = mode, clipped = VK_TRUE, oldSwapchain = old,
    };
    vkDeviceWaitIdle(vk.device);
    if !vk_check(vkCreateSwapchainKHR(vk.device, *info, null, *s.swapchain), "vkCreateSwapchainKHR") { s.swapchain = old; return false; }
    release_images(s);
    if old  vkDestroySwapchainKHR(vk.device, old, null);
    s.w = extent.width;
    s.h = extent.height;
    s.vsync = vsync;
    s.out_of_date = false;
    count: u32;
    vkGetSwapchainImagesKHR(vk.device, s.swapchain, *count, null);
    array_resize(*s.images, count);
    vkGetSwapchainImagesKHR(vk.device, s.swapchain, *count, s.images.data);
    array_resize(*s.views, count);
    array_resize(*s.layouts, count);
    array_resize(*s.rendered, count);
    semaphore_info := VkSemaphoreCreateInfo.{};
    for s.images {
        s.views[it_index] = vk_image_view(it, s.format);
        s.layouts[it_index] = VK_IMAGE_LAYOUT_UNDEFINED;
        vkCreateSemaphore(vk.device, *semaphore_info, null, *s.rendered[it_index]);
    }
    return true;
}

vk_swapchain_destroy :: (s: *Vk_Swapchain) {
    if !vk.device  return;
    vkDeviceWaitIdle(vk.device);
    release_images(s);
    if s.swapchain  vkDestroySwapchainKHR(vk.device, s.swapchain, null);
    if s.surface  vkDestroySurfaceKHR(vk.instance, s.surface, null);
    array_free(s.images); array_free(s.views); array_free(s.layouts); array_free(s.rendered);
    s.* = .{};
}

// The next image to draw into (its index), once `acquired` is signalled;
// -1 when there is none now (out of date: rebuild; or a timeout).
vk_swapchain_acquire :: (s: *Vk_Swapchain, acquired: VkSemaphore, timeout_ns: u64 = 1_000_000_000) -> s64 {
    if !s.swapchain || s.out_of_date  return -1;
    index: u32;
    result := vkAcquireNextImageKHR(vk.device, s.swapchain, timeout_ns, acquired, 0, *index);
    if result == VK_ERROR_OUT_OF_DATE_KHR { s.out_of_date = true; return -1; }
    if result == VK_SUBOPTIMAL_KHR  s.out_of_date = true;   // drawn this time, rebuilt before the next
    else if result != VK_SUCCESS  return -1;
    return index;
}

// Presents image `index` once its `rendered` semaphore is signalled.
// Returns the present id (VK_KHR_present_id; 0 without it).
vk_swapchain_present :: (s: *Vk_Swapchain, index: s64) -> u64 {
    info := VkPresentInfoKHR.{
        waitSemaphoreCount = 1, pWaitSemaphores = *s.rendered[index],
        swapchainCount = 1, pSwapchains = *s.swapchain, pImageIndices = cast(*u32) *index,
    };
    id_value: u64;
    present_id := VkPresentIdKHR.{swapchainCount = 1, pPresentIds = *id_value};
    image_index := cast(u32) index;
    info.pImageIndices = *image_index;
    if vk.has_present_wait {
        s.present_id += 1;
        id_value = s.present_id;
        info.pNext = *present_id;
    }
    lock(*vk.queue_lock);
    result := vkQueuePresentKHR(vk.queue, *info);
    unlock(*vk.queue_lock);
    if result == VK_ERROR_OUT_OF_DATE_KHR || result == VK_SUBOPTIMAL_KHR  s.out_of_date = true;
    return id_value;
}

#scope_file

release_images :: (s: *Vk_Swapchain) {
    for s.views  if it  vkDestroyImageView(vk.device, it, null);
    for s.rendered  if it  vkDestroySemaphore(vk.device, it, null);
    array_reset_keeping_memory(*s.views);
    array_reset_keeping_memory(*s.rendered);
}

check_device :: (physical: VkPhysicalDevice, props: *VkPhysicalDeviceProperties, target: Vk_Present_Target) -> family: u32, problem: string {
    if props.apiVersion < VK_API_VERSION_1_2  return 0, tprint("Vulkan %.% only", vk_api_version_major(props.apiVersion), vk_api_version_minor(props.apiVersion));
    available := device_extensions(physical);
    if !array_find(available, "VK_KHR_push_descriptor")  return 0, "no VK_KHR_push_descriptor";
    if props.apiVersion < VK_API_VERSION_1_3 {
        if !array_find(available, "VK_KHR_dynamic_rendering")  return 0, "no dynamic rendering";
        if !array_find(available, "VK_KHR_synchronization2")  return 0, "no synchronization2";
    }
    if target.system != .NONE && !array_find(available, "VK_KHR_swapchain")  return 0, "can't present";
    count: u32;
    vkGetPhysicalDeviceQueueFamilyProperties(physical, *count, null);
    families := NewArray(count, VkQueueFamilyProperties,, temp);
    vkGetPhysicalDeviceQueueFamilyProperties(physical, *count, families.data);
    for families {
        if !(it.queueFlags & VK_QUEUE_GRAPHICS_BIT)  continue;
        index := cast(u32) it_index;
        if target.system == .XLIB {
            if !vkGetPhysicalDeviceXlibPresentationSupportKHR || !vkGetPhysicalDeviceXlibPresentationSupportKHR(physical, index, target.display, target.visual)  continue;
        } else if target.system == .WAYLAND {
            if !vkGetPhysicalDeviceWaylandPresentationSupportKHR || !vkGetPhysicalDeviceWaylandPresentationSupportKHR(physical, index, target.display)  continue;
        }
        return index, "";
    }
    return 0, ifx target.system != .NONE then "can't present to this display" else "no graphics queue";
}

instance_extensions :: () -> [] string {
    count: u32;
    vkEnumerateInstanceExtensionProperties(null, *count, null);
    props := NewArray(count, VkExtensionProperties,, temp);
    vkEnumerateInstanceExtensionProperties(null, *count, props.data);
    names := NewArray(count, string,, temp);
    for props  names[it_index] = copy_temporary_string(to_string(it.extensionName.data));
    return names;
}

device_extensions :: (physical: VkPhysicalDevice) -> [] string {
    count: u32;
    vkEnumerateDeviceExtensionProperties(physical, null, *count, null);
    props := NewArray(count, VkExtensionProperties,, temp);
    vkEnumerateDeviceExtensionProperties(physical, null, *count, props.data);
    names := NewArray(count, string,, temp);
    for props  names[it_index] = copy_temporary_string(to_string(it.extensionName.data));
    return names;
}

layer_available :: (name: string) -> bool {
    count: u32;
    vkEnumerateInstanceLayerProperties(*count, null);
    props := NewArray(count, VkLayerProperties,, temp);
    vkEnumerateInstanceLayerProperties(*count, props.data);
    for props  if to_string(it.layerName.data) == name  return true;
    return false;
}

validation_count: s32;

// The validation layer's messages (on whatever thread made the call: no
// Jai context of ours, so it writes with write(2) only).
validation_message :: (severity: u32, types: u32, data: *VkDebugUtilsMessengerCallbackDataEXT, user: *void) -> VkBool32 #c_call {
    if !data || !data.pMessage  return VK_FALSE;
    validation_count += 1;
    if validation_count > 200  return VK_FALSE;   // enough to go on
    prefix := ifx severity & VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT then "Vulkan validation error: " else "Vulkan validation: ";
    write(2, prefix.data, cast(u64) prefix.count);
    n: u64 = 0;
    while (data.pMessage + n).*  n += 1;
    write(2, data.pMessage, n);
    write(2, "\n".data, 1);
    return VK_FALSE;
}
