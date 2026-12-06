#include <napi/native_api.h>

#include <cstdio>
#include <string>
#include <vector>

#include "audio_codec_napi.h"

#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <native_buffer/native_buffer.h>

namespace {

struct Resolution {
    int width;
    int height;
    const char *label;
};

static const Resolution kResolutions[] = {
    {7680, 4320, "8K"},
    {3840, 2160, "4K"},
    {2560, 1440, "2K"},
    {1920, 1080, "1080p"},
    {1280, 720, "720p"},
    {854, 480, "480p"},
};

static std::string QueryCapability(const char *mime, bool encoder)
{
    OH_AVCapability *cap = OH_AVCodec_GetCapabilityByCategory(mime, encoder, HARDWARE);
    if (!cap)
        return "{\"supported\":false,\"items\":[],\"profiles\":[],\"pixels\":[],\"nativeFormats\":[]}";

    std::string items;
    for (const Resolution &res : kResolutions) {
        if (!OH_AVCapability_IsVideoSizeSupported(cap, res.width, res.height))
            continue;
        OH_AVRange fps = {0, 0};
        OH_AVErrCode err = OH_AVCapability_GetVideoFrameRateRangeForSize(
            cap, res.width, res.height, &fps);
        char item[96];
        if (err == AV_ERR_OK && fps.maxVal > 0) {
            if (fps.minVal == fps.maxVal)
                snprintf(item, sizeof(item), "%s %dfps", res.label, fps.maxVal);
            else
                snprintf(item, sizeof(item), "%s %d-%dfps", res.label, fps.minVal, fps.maxVal);
        } else {
            snprintf(item, sizeof(item), "%s 支持", res.label);
        }
        if (!items.empty())
            items += ",";
        items += "\"";
        items += item;
        items += "\"";
    }

    std::string profiles;
    const int32_t *profileList = nullptr;
    uint32_t profileNum = 0;
    if (OH_AVCapability_GetSupportedProfiles(cap, &profileList, &profileNum) == AV_ERR_OK) {
        for (uint32_t i = 0; i < profileNum; i++) {
            if (!profiles.empty())
                profiles += ",";
            profiles += std::to_string(profileList[i]);
        }
    }

    std::string pixels;
    const int32_t *pixelList = nullptr;
    uint32_t pixelNum = 0;
    if (OH_AVCapability_GetVideoSupportedPixelFormats(cap, &pixelList, &pixelNum) == AV_ERR_OK) {
        for (uint32_t i = 0; i < pixelNum; i++) {
            if (!pixels.empty())
                pixels += ",";
            pixels += std::to_string(pixelList[i]);
        }
    }

    std::string nativeFormats;
    const OH_NativeBuffer_Format *formatList = nullptr;
    uint32_t formatNum = 0;
    if (OH_AVCapability_GetVideoSupportedNativeBufferFormats(cap, &formatList, &formatNum) == AV_ERR_OK) {
        for (uint32_t i = 0; i < formatNum; i++) {
            if (!nativeFormats.empty())
                nativeFormats += ",";
            nativeFormats += std::to_string(static_cast<int32_t>(formatList[i]));
        }
    }

    return "{\"supported\":true,\"items\":[" + items + "],\"profiles\":[" + profiles +
           "],\"pixels\":[" + pixels + "],\"nativeFormats\":[" + nativeFormats + "]}";
}

static std::string BuildCapabilitiesJson()
{
    std::string json = "{";
    json += "\"h264Decode\":" + QueryCapability(OH_AVCODEC_MIMETYPE_VIDEO_AVC, false) + ",";
    json += "\"h265Decode\":" + QueryCapability(OH_AVCODEC_MIMETYPE_VIDEO_HEVC, false) + ",";
    json += "\"h266Decode\":" + QueryCapability(OH_AVCODEC_MIMETYPE_VIDEO_VVC, false) + ",";
    json += "\"h264Encode\":" + QueryCapability(OH_AVCODEC_MIMETYPE_VIDEO_AVC, true) + ",";
    json += "\"h265Encode\":" + QueryCapability(OH_AVCODEC_MIMETYPE_VIDEO_HEVC, true);
    json += "}";
    return json;
}

static napi_value GetCodecCapabilities(napi_env env, napi_callback_info info)
{
    (void)info;
    std::string json = BuildCapabilitiesJson();
    napi_value result;
    napi_create_string_utf8(env, json.c_str(), json.size(), &result);
    return result;
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        {"getCodecCapabilities", nullptr, GetCodecCapabilities, nullptr, nullptr, nullptr,
         napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    RegisterAudioCodecFunctions(env, exports);
    return exports;
}
EXTERN_C_END

static napi_module capModule = {
    1,
    0,
    nullptr,
    Init,
    "ohcaps",
    nullptr,
    {0},
};

extern "C" __attribute__((constructor)) void RegisterCapsModule(void)
{
    napi_module_register(&capModule);
}
