"""Generate app/src/platform/vulkan/vk_bindings.jai from the Vulkan registry.

    python3 tools/vk_gen.py [/usr/share/vulkan/registry/vk.xml]

Only what the app and the game's presenter use (COMMANDS and EXTRA_TYPES
below), with every type they need. Functions are pointers, filled by the
loader procedures at the end (vk_load_global, vk_load_instance,
vk_load_device) through vkGetInstanceProcAddr, which platform/vulkan/
vk_common.jai gets from libvulkan.so.1 with dlopen: nothing links Vulkan
when the program starts (docs/native-app.md "On Linux").

Conventions in the output: enums and flag bits are plain integer types and
constants with their C names (VkFormat :: s32; VK_FORMAT_R8_UNORM :: 9;),
dispatchable handles are *void, the others u64, function pointer types
(callbacks) *void. A struct's sType defaults to its own value, so
`VkImageCreateInfo.{...}` needs no sType.

Developer tool (the registry comes with the Vulkan headers: libvulkan-dev
on Debian/Ubuntu/Mint, vulkan-headers elsewhere). The output is committed:
building the app needs no registry.
"""

import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "app/src/platform/vulkan/vk_bindings.jai"

# Commands used. Promoted ones are asked for by their core name; the loader
# falls back to the extension's name (aliases in the registry).
COMMANDS = """
vkGetInstanceProcAddr vkGetDeviceProcAddr
vkEnumerateInstanceVersion vkEnumerateInstanceExtensionProperties vkEnumerateInstanceLayerProperties vkCreateInstance
vkDestroyInstance vkEnumeratePhysicalDevices vkGetPhysicalDeviceProperties vkGetPhysicalDeviceProperties2
vkGetPhysicalDeviceFeatures2 vkGetPhysicalDeviceQueueFamilyProperties vkGetPhysicalDeviceMemoryProperties
vkGetPhysicalDeviceFormatProperties vkEnumerateDeviceExtensionProperties vkCreateDevice
vkGetPhysicalDeviceSurfaceSupportKHR vkGetPhysicalDeviceSurfaceCapabilitiesKHR vkGetPhysicalDeviceSurfaceFormatsKHR
vkGetPhysicalDeviceSurfacePresentModesKHR vkDestroySurfaceKHR
vkCreateXlibSurfaceKHR vkCreateWaylandSurfaceKHR
vkGetPhysicalDeviceXlibPresentationSupportKHR vkGetPhysicalDeviceWaylandPresentationSupportKHR
vkCreateDebugUtilsMessengerEXT vkDestroyDebugUtilsMessengerEXT
vkDestroyDevice vkGetDeviceQueue vkDeviceWaitIdle vkQueueWaitIdle vkQueueSubmit vkQueuePresentKHR
vkCreateSwapchainKHR vkDestroySwapchainKHR vkGetSwapchainImagesKHR vkAcquireNextImageKHR vkWaitForPresentKHR
vkAllocateMemory vkFreeMemory vkMapMemory vkUnmapMemory vkFlushMappedMemoryRanges vkInvalidateMappedMemoryRanges
vkCreateBuffer vkDestroyBuffer vkGetBufferMemoryRequirements vkBindBufferMemory
vkCreateImage vkDestroyImage vkGetImageMemoryRequirements vkBindImageMemory
vkCreateImageView vkDestroyImageView vkCreateSampler vkDestroySampler
vkCreateShaderModule vkDestroyShaderModule
vkCreateDescriptorSetLayout vkDestroyDescriptorSetLayout vkCreatePipelineLayout vkDestroyPipelineLayout
vkCreateGraphicsPipelines vkDestroyPipeline
vkCreateCommandPool vkDestroyCommandPool vkResetCommandPool vkAllocateCommandBuffers vkFreeCommandBuffers
vkBeginCommandBuffer vkEndCommandBuffer vkResetCommandBuffer
vkCreateFence vkDestroyFence vkWaitForFences vkResetFences vkGetFenceStatus
vkCreateSemaphore vkDestroySemaphore
vkCmdBeginRendering vkCmdEndRendering vkCmdPipelineBarrier2
vkCmdBindPipeline vkCmdBindVertexBuffers vkCmdPushDescriptorSetKHR vkCmdSetViewport vkCmdSetScissor
vkCmdDraw vkCmdCopyBufferToImage vkCmdCopyImageToBuffer vkCmdClearColorImage vkCmdBlitImage vkCmdPushConstants
""".split()

# Types reached only through pNext chains or used on their own.
EXTRA_TYPES = """
VkPhysicalDeviceVulkan11Features VkPhysicalDeviceVulkan12Features VkPhysicalDeviceVulkan13Features
VkPhysicalDeviceDynamicRenderingFeatures VkPhysicalDeviceSynchronization2Features VkPhysicalDeviceImageRobustnessFeatures
VkPhysicalDevicePresentIdFeaturesKHR VkPhysicalDevicePresentWaitFeaturesKHR VkPresentIdKHR
VkPhysicalDeviceDriverProperties VkPhysicalDevicePushDescriptorPropertiesKHR
VkDebugUtilsMessengerCreateInfoEXT VkDebugUtilsMessengerCallbackDataEXT
VkClearValue VkResult VkObjectType VkVendorId VkPipelineRenderingCreateInfo
""".split()

# Extensions whose enum values are wanted (all of a needed enum's values
# are emitted anyway; this adds the values extensions add to it).
JAI_RESERVED = {"float32", "float64", "int", "float", "string", "bool", "type", "Type", "context", "it", "it_index",
                "cast", "inline", "using", "defer", "null", "true", "false", "struct", "union", "enum", "if", "else",
                "case", "for", "while", "return", "break", "continue", "size_of", "type_of", "s8", "s16", "s32", "s64",
                "u8", "u16", "u32", "u64"}

C_TYPES = {
    "void": "void", "char": "u8", "float": "float32", "double": "float64",
    "uint8_t": "u8", "uint16_t": "u16", "uint32_t": "u32", "uint64_t": "u64",
    "int8_t": "s8", "int16_t": "s16", "int32_t": "s32", "int64_t": "s64",
    "size_t": "u64", "int": "s32",
    # Platform types (only ever behind pointers, or XIDs).
    "Display": "void", "Window": "u64", "VisualID": "u64",
    "wl_display": "void", "wl_surface": "void",
}


def main():
    registry = Path(sys.argv[1] if len(sys.argv) > 1 else "/usr/share/vulkan/registry/vk.xml")
    root = ET.parse(registry).getroot()

    types = {}          # name -> element
    for t in root.find("types"):
        if t.tag != "type":
            continue
        name = t.get("name") or (t.find("name").text if t.find("name") is not None else None)
        if name:
            types[name] = t

    commands = {}       # name -> element (aliases resolved separately)
    aliases_of = {}     # core name -> [alias names]
    for c in root.find("commands"):
        if c.get("alias"):
            aliases_of.setdefault(c.get("alias"), []).append(c.get("name"))
            continue
        commands[c.find("proto").find("name").text] = c

    # Enum values: the <enums> blocks, then what features and extensions add.
    enum_values = {}    # enum type -> [(name, value or alias)]
    constants = []      # API constants
    for e in root.findall("enums"):
        name = e.get("name")
        if name == "API Constants":
            for v in e.findall("enum"):
                if v.get("alias"):
                    continue
                constants.append((v.get("name"), v.get("value"), v.get("type")))
            continue
        vals = enum_values.setdefault(name, [])
        for v in e.findall("enum"):
            vals.append(enum_value(v, None))
    for block in list(root.findall("feature")) + list(root.find("extensions")):
        ext_number = block.get("number") if block.tag == "extension" else None
        if block.tag == "extension" and block.get("supported") == "disabled":
            continue
        for req in block.findall("require"):
            for v in req.findall("enum"):
                if v.get("extends"):
                    vals = enum_values.setdefault(v.get("extends"), [])
                    item = enum_value(v, ext_number)
                    if item[0] not in [x[0] for x in vals]:
                        vals.append(item)

    # The types needed, transitively.
    needed = []
    seen = set()

    def need(name):
        if name in seen or name in C_TYPES:
            return
        seen.add(name)
        t = types.get(name)
        if t is None:
            return
        if t.get("alias"):
            need(t.get("alias"))
        cat = t.get("category")
        if cat in ("struct", "union"):
            for m in t.findall("member"):
                need(m.find("type").text)
        if cat == "bitmask":
            req = t.get("requires") or t.get("bitvalues")
            if req:
                need(req)
        needed.append(name)

    for c in COMMANDS:
        cmd = commands[c]
        need(cmd.find("proto").find("type").text)
        for p in cmd.findall("param"):
            if p.get("api") == "vulkansc":
                continue
            need(p.find("type").text)
    for t in EXTRA_TYPES:
        need(t)
    need("VkStructureType")

    out = []
    w = out.append
    w("// Generated by tools/vk_gen.py from the Vulkan registry (vk.xml " + header_version(root) + "): don't edit.")
    w("// Only what the app and the game's presenter use; functions are loaded at")
    w("// run time (vk_load_global, vk_load_instance, vk_load_device).")
    w("")
    w("VK_API_VERSION_1_2 :: (1 << 22) | (2 << 12);")
    w("VK_API_VERSION_1_3 :: (1 << 22) | (3 << 12);")
    w("vk_api_version_major :: (v: u32) -> u32 { return (v >> 22) & 0x7F; }")
    w("vk_api_version_minor :: (v: u32) -> u32 { return (v >> 12) & 0x3FF; }")
    w("")
    for name, value, ctype in constants:
        w(f"{name} :: {constant(value, ctype)};")
    w("")

    emitted_enums = set()
    for name in needed:
        t = types[name]
        cat = t.get("category")
        if t.get("alias"):
            w(f"{name} :: {t.get('alias')};")
            continue
        if cat == "basetype":
            base = t.find("type")
            jt = C_TYPES.get(base.text, base.text) if base is not None else "*void"
            if "*" in "".join(t.itertext()):
                jt = "*void"
            w(f"{name} :: {jt};")
        elif cat == "handle":
            dispatchable = t.find("type").text == "VK_DEFINE_HANDLE"
            w(f"{name} :: {'*void' if dispatchable else 'u64'};")
        elif cat == "bitmask":
            wide = "VkFlags64" in "".join(t.itertext())
            w(f"{name} :: {'u64' if wide else 'u32'};")
        elif cat == "enum":
            wide = False
            for e in root.findall("enums"):
                if e.get("name") == name and e.get("bitwidth") == "64":
                    wide = True
            is_bits = "FlagBits" in name
            jt = "u64" if wide else ("u32" if is_bits else "s32")
            w(f"{name} :: {jt};")
            if name not in emitted_enums:
                emitted_enums.add(name)
                for vname, value, alias in enum_values.get(name, []):
                    if alias:
                        w(f"{vname} :: {alias};")
                    else:
                        w(f"{vname} : {name} : {value};")   # typed: ifx and | keep the type
        elif cat == "funcpointer":
            w(f"{name} :: *void;")
        elif cat in ("struct", "union"):
            emit_struct(w, t, name, cat)
        w("")

    # Commands: a type and a pointer each.
    for c in COMMANDS:
        cmd = commands[c]
        ret = cmd.find("proto").find("type").text
        params = []
        for p in cmd.findall("param"):
            if p.get("api") == "vulkansc":
                continue
            pname = fix_name(p.find("name").text)
            params.append(f"{pname}: {member_type(p)}")
        rt = "" if ret == "void" else f" -> {C_TYPES.get(ret, ret)}"
        w(f"PFN_{c} :: #type ({', '.join(params)}){rt} #c_call;")
        w(f"{c}: PFN_{c};")
    w("")

    def level(c):
        cmd = commands[c]
        first = cmd.find("param").find("type").text if cmd.find("param") is not None else ""
        if c in ("vkGetInstanceProcAddr",):
            return "skip"
        if c in ("vkCreateInstance", "vkEnumerateInstanceVersion", "vkEnumerateInstanceExtensionProperties", "vkEnumerateInstanceLayerProperties"):
            return "global"
        if c == "vkGetDeviceProcAddr" or first in ("VkInstance", "VkPhysicalDevice"):
            return "instance"
        return "device"

    def loads(which, getter, handle):
        for c in COMMANDS:
            if level(c) != which:
                continue
            w(f"    {c} = cast(PFN_{c}) {getter}({handle}, \"{c}\".data);")
            for a in aliases_of.get(c, []):
                w(f"    if !{c}  {c} = cast(PFN_{c}) {getter}({handle}, \"{a}\".data);")

    w("// The global functions, from vkGetInstanceProcAddr (libvulkan's own).")
    w("vk_load_global :: (get: PFN_vkGetInstanceProcAddr) {")
    w("    vkGetInstanceProcAddr = get;")
    loads("global", "vkGetInstanceProcAddr", "null")
    w("}")
    w("")
    w("vk_load_instance :: (instance: VkInstance) {")
    loads("instance", "vkGetInstanceProcAddr", "instance")
    w("}")
    w("")
    w("// The device's functions: they skip the loader's dispatch. A function of")
    w("// an extension that isn't enabled stays null.")
    w("vk_load_device :: (device: VkDevice) {")
    loads("device", "vkGetDeviceProcAddr", "device")
    w("}")

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("\n".join(out) + "\n")
    print(f"{OUT.relative_to(ROOT)}: {len(needed)} types, {len(COMMANDS)} commands")


def header_version(root):
    for t in root.find("types"):
        if t.get("category") == "define":
            text = "".join(t.itertext())
            m = re.search(r"VK_HEADER_VERSION\s+(\d+)", text)
            if m and "COMPLETE" not in text:
                return "1.3." + m.group(1)
    return "?"


def enum_value(v, ext_number):
    name = v.get("name")
    if v.get("alias"):
        return (name, None, v.get("alias"))
    if v.get("value") is not None:
        val = v.get("value")
        val = val.rstrip("U").rstrip("L") if val.startswith("0x") or val.lstrip("-").isdigit() or val.endswith("U") else val
        if val.startswith('"'):
            return (name, val, None)
        return (name, val, None)
    if v.get("bitpos") is not None:
        return (name, f"0x{1 << int(v.get('bitpos')):X}", None)
    if v.get("offset") is not None:
        n = int(v.get("extnumber") or ext_number)
        value = 1000000000 + (n - 1) * 1000 + int(v.get("offset"))
        if v.get("dir") == "-":
            value = -value
        return (name, str(value), None)
    return (name, "0", None)


def constant(value, ctype):
    v = value.strip("()")
    if v in ("~0U",):
        return "0xFFFF_FFFF"
    if v in ("~1U",):
        return "0xFFFF_FFFE"
    if v in ("~2U",):
        return "0xFFFF_FFFD"
    if v in ("~0ULL",):
        return "0xFFFF_FFFF_FFFF_FFFF"
    if v.endswith("F") and "." in v:
        return v[:-1]
    return v.rstrip("U")


def fix_name(name):
    return name + "_" if name in JAI_RESERVED else name


def member_type(m):
    """The Jai type of a <member> or <param>: pointers and arrays included."""
    base = m.find("type").text
    jt = C_TYPES.get(base, base)
    # The text between the type and the name holds the pointer stars.
    between = (m.find("type").tail or "")
    stars = between.count("*")
    name_el = m.find("name")
    tail = name_el.tail or ""
    array = ""
    m_arr = re.match(r"\s*\[(\d+)\]", tail)
    if m_arr:
        array = f"[{m_arr.group(1)}] "
        m_arr2 = re.match(r"\s*\[(\d+)\]\s*\[(\d+)\]", tail)
        if m_arr2:
            array = f"[{m_arr2.group(1)}] [{m_arr2.group(2)}] "
    elif tail.strip().startswith("[") and m.find("enum") is not None:
        array = f"[{m.find('enum').text}] "
    if jt == "void" and stars == 0:
        return "void"
    return array + "*" * stars + jt


def emit_struct(w, t, name, cat):
    members = [m for m in t.findall("member") if m.get("api") != "vulkansc"]
    bitfields = any(":" in (m.find("name").tail or "") for m in members)
    if bitfields:
        w(f"{name} :: struct {{ _opaque: [{sum(1 for _ in members) * 8}] u8; }}   // (bitfields: not used)")
        return
    if cat == "union":
        w(f"{name} :: union {{")
    else:
        w(f"{name} :: struct {{")
    for m in members:
        mname = fix_name(m.find("name").text)
        mt = member_type(m)
        default = ""
        if mname == "sType" and m.get("values"):
            default = f" = {m.get('values')}"
        w(f"    {mname}: {mt}{default};")
    w("}")


if __name__ == "__main__":
    main()
