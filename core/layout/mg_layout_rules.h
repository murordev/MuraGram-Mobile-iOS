#ifndef MG_LAYOUT_RULES_H
#define MG_LAYOUT_RULES_H

#include <stddef.h>
#include <stdint.h>

typedef enum mg_device_tier {
    MG_TIER_LOW = 0,      /* <= 512 MB RAM (iPhone 4/4S, iPad 2/mini 1, iOS 5-9) */
    MG_TIER_AVERAGE = 1,  /* 1 GB RAM (iPhone 5/5S/6) */
    MG_TIER_HIGH = 2      /* >= 2 GB RAM (iPhone 6s..17 Pro, iOS 10..27) */
} mg_device_tier;

typedef enum mg_glass_mode {
    MG_GLASS_CG_FALLBACK = 0,   /* iOS 5-7: pre-rendered translucent CG surfaces */
    MG_GLASS_BLUR_EFFECT = 1,   /* iOS 8-25: UIVisualEffectView blur + specular hairline */
    MG_GLASS_LIQUID = 2         /* iOS 26-27: Telegram 13.5 Liquid Glass capsules & refraction */
} mg_glass_mode;

typedef struct mg_ui_metrics {
    float tab_bar_height;
    float tab_capsule_radius;
    float nav_bar_height;
    float chat_row_height;
    float avatar_size_list;
    float avatar_size_chat;
    float bubble_max_width;
    float bubble_radius;
    float composer_height;
    int enable_blur;
    int enable_spring_motion;
    int avatar_cache_mb;
    int media_cache_mb;
} mg_ui_metrics;

mg_device_tier mg_classify_device(uint64_t physical_ram_bytes, uint32_t cpu_cores);
mg_glass_mode mg_select_glass_mode(int ios_major, mg_device_tier tier);
void mg_compute_ui_metrics(float screen_width, int ios_major, mg_device_tier tier, mg_ui_metrics *out);

#endif
