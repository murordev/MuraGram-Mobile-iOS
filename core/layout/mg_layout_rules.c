#include "mg_layout_rules.h"

#include <string.h>

mg_device_tier mg_classify_device(uint64_t physical_ram_bytes, uint32_t cpu_cores) {
    uint64_t mb = physical_ram_bytes / (1024ull * 1024ull);
    if (mb <= 600ull || cpu_cores <= 1u) return MG_TIER_LOW;
    if (mb <= 1400ull) return MG_TIER_AVERAGE;
    return MG_TIER_HIGH;
}

mg_glass_mode mg_select_glass_mode(int ios_major, mg_device_tier tier) {
    if (ios_major >= 26) return MG_GLASS_LIQUID;
    if (ios_major >= 8 && tier != MG_TIER_LOW) return MG_GLASS_BLUR_EFFECT;
    if (ios_major >= 8) return MG_GLASS_BLUR_EFFECT;
    return MG_GLASS_CG_FALLBACK;
}

void mg_compute_ui_metrics(float screen_width, int ios_major, mg_device_tier tier, mg_ui_metrics *out) {
    (void)ios_major;
    if (!out) return;
    memset(out, 0, sizeof(*out));
    if (screen_width < 320.0f) screen_width = 320.0f;

    int small = (screen_width <= 320.0f);
    /* Telegram-iOS-master v13.5 floating Liquid Glass geometry
       (TabBarItemsLayout.swift, ChatMessageItemCommon.swift, ChatTextInputPanelNode.swift) */
    out->tab_bar_height = small ? 52.0f : 62.0f;
    out->tab_capsule_radius = out->tab_bar_height * 0.5f;
    out->nav_bar_height = 44.0f;
    out->chat_row_height = small ? 72.0f : 76.0f;
    out->avatar_size_list = small ? 56.0f : 60.0f;
    out->avatar_size_chat = 34.0f;
    if (screen_width <= 500.0f) {
        out->bubble_max_width = screen_width - 36.0f;
    } else {
        out->bubble_max_width = screen_width * 0.65f;
    }
    if (out->bubble_max_width > 440.0f) out->bubble_max_width = 440.0f;
    out->bubble_radius = 16.0f;
    out->composer_height = 45.0f;

    out->enable_blur = (ios_major >= 13 && tier == MG_TIER_HIGH) ? 1 : 0;
    out->enable_spring_motion = (tier != MG_TIER_LOW) ? 1 : 0;
    out->avatar_cache_mb = (tier == MG_TIER_LOW) ? 10 : (tier == MG_TIER_AVERAGE ? 20 : 36);
    out->media_cache_mb = (tier == MG_TIER_LOW) ? 64 : 160;
}
