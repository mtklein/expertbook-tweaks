#include <string.h>
#include <vulkan/vulkan.h>
#include <vulkan/vk_layer.h>

#define SLOTS 16
#define SIDE 8192

static struct {
    void *key;
    PFN_vkGetInstanceProcAddr next;
    PFN_vkDestroyInstance destroy;
    PFN_vkGetPhysicalDeviceVideoCapabilitiesKHR caps;
} instances[SLOTS];

static struct {
    void *key;
    PFN_vkGetDeviceProcAddr next;
    PFN_vkDestroyDevice destroy;
} devices[SLOTS];

static void *key(void *handle) { return *(void **)handle; }

static int instance_slot(void *k) {
    for (int i = 0; i < SLOTS; i++)
        if (instances[i].key == k) return i;
    return -1;
}

static int device_slot(void *k) {
    for (int i = 0; i < SLOTS; i++)
        if (devices[i].key == k) return i;
    return -1;
}

static VKAPI_ATTR VkResult VKAPI_CALL video_capabilities(VkPhysicalDevice gpu, const VkVideoProfileInfoKHR *profile,
                                                         VkVideoCapabilitiesKHR *out) {
    int i = instance_slot(key(gpu));
    if (i < 0 || !instances[i].caps) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult r = instances[i].caps(gpu, profile, out);
    if (r == VK_SUCCESS && profile->videoCodecOperation == VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR) {
        if (out->maxCodedExtent.width < SIDE) out->maxCodedExtent.width = SIDE;
        if (out->maxCodedExtent.height < SIDE) out->maxCodedExtent.height = SIDE;
    }
    return r;
}

static VKAPI_ATTR VkResult VKAPI_CALL create_instance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *alloc,
                                                      VkInstance *out) {
    VkLayerInstanceCreateInfo *link = (VkLayerInstanceCreateInfo *)info->pNext;
    while (link && !(link->sType == VK_STRUCTURE_TYPE_LOADER_INSTANCE_CREATE_INFO && link->function == VK_LAYER_LINK_INFO))
        link = (VkLayerInstanceCreateInfo *)link->pNext;
    if (!link) return VK_ERROR_INITIALIZATION_FAILED;
    PFN_vkGetInstanceProcAddr next = link->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    link->u.pLayerInfo = link->u.pLayerInfo->pNext;
    PFN_vkCreateInstance create = (PFN_vkCreateInstance)next(VK_NULL_HANDLE, "vkCreateInstance");
    VkResult r = create(info, alloc, out);
    if (r != VK_SUCCESS) return r;
    int i = instance_slot(NULL);
    if (i < 0) return r;
    instances[i].next = next;
    instances[i].destroy = (PFN_vkDestroyInstance)next(*out, "vkDestroyInstance");
    instances[i].caps = (PFN_vkGetPhysicalDeviceVideoCapabilitiesKHR)next(*out, "vkGetPhysicalDeviceVideoCapabilitiesKHR");
    instances[i].key = key(*out);
    return r;
}

static VKAPI_ATTR void VKAPI_CALL destroy_instance(VkInstance instance, const VkAllocationCallbacks *alloc) {
    if (!instance) return;
    int i = instance_slot(key(instance));
    if (i < 0) return;
    PFN_vkDestroyInstance destroy = instances[i].destroy;
    instances[i].key = NULL;
    destroy(instance, alloc);
}

static VKAPI_ATTR VkResult VKAPI_CALL create_device(VkPhysicalDevice gpu, const VkDeviceCreateInfo *info,
                                                    const VkAllocationCallbacks *alloc, VkDevice *out) {
    VkLayerDeviceCreateInfo *link = (VkLayerDeviceCreateInfo *)info->pNext;
    while (link && !(link->sType == VK_STRUCTURE_TYPE_LOADER_DEVICE_CREATE_INFO && link->function == VK_LAYER_LINK_INFO))
        link = (VkLayerDeviceCreateInfo *)link->pNext;
    if (!link) return VK_ERROR_INITIALIZATION_FAILED;
    PFN_vkGetInstanceProcAddr next_instance = link->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    PFN_vkGetDeviceProcAddr next = link->u.pLayerInfo->pfnNextGetDeviceProcAddr;
    link->u.pLayerInfo = link->u.pLayerInfo->pNext;
    PFN_vkCreateDevice create = (PFN_vkCreateDevice)next_instance(VK_NULL_HANDLE, "vkCreateDevice");
    VkResult r = create(gpu, info, alloc, out);
    if (r != VK_SUCCESS) return r;
    int i = device_slot(NULL);
    if (i < 0) return r;
    devices[i].next = next;
    devices[i].destroy = (PFN_vkDestroyDevice)next(*out, "vkDestroyDevice");
    devices[i].key = key(*out);
    return r;
}

static VKAPI_ATTR void VKAPI_CALL destroy_device(VkDevice device, const VkAllocationCallbacks *alloc) {
    if (!device) return;
    int i = device_slot(key(device));
    if (i < 0) return;
    PFN_vkDestroyDevice destroy = devices[i].destroy;
    devices[i].key = NULL;
    destroy(device, alloc);
}

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL decode_size_device_proc(VkDevice device, const char *name) {
    if (!strcmp(name, "vkGetDeviceProcAddr")) return (PFN_vkVoidFunction)decode_size_device_proc;
    int i = device ? device_slot(key(device)) : -1;
    if (i < 0) return NULL;
    if (!strcmp(name, "vkDestroyDevice")) return (PFN_vkVoidFunction)destroy_device;
    return devices[i].next(device, name);
}

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL decode_size_instance_proc(VkInstance instance, const char *name) {
    if (!strcmp(name, "vkGetInstanceProcAddr")) return (PFN_vkVoidFunction)decode_size_instance_proc;
    if (!strcmp(name, "vkCreateInstance")) return (PFN_vkVoidFunction)create_instance;
    if (!strcmp(name, "vkCreateDevice")) return (PFN_vkVoidFunction)create_device;
    if (!strcmp(name, "vkGetDeviceProcAddr")) return (PFN_vkVoidFunction)decode_size_device_proc;
    int i = instance ? instance_slot(key(instance)) : -1;
    if (i < 0) return NULL;
    if (!strcmp(name, "vkDestroyInstance")) return (PFN_vkVoidFunction)destroy_instance;
    if (!strcmp(name, "vkDestroyDevice")) return (PFN_vkVoidFunction)destroy_device;
    if (!strcmp(name, "vkGetPhysicalDeviceVideoCapabilitiesKHR") && instances[i].caps)
        return (PFN_vkVoidFunction)video_capabilities;
    return instances[i].next(instance, name);
}
