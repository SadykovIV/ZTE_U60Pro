#ifndef ZTE_LAUNCHER_BACKEND_H
#define ZTE_LAUNCHER_BACKEND_H
#include <pthread.h>
#include <stdint.h>
#include "telemetry.h"
#include "info-layout.h"
#define MAX_PROFILES 1024
#define MAX_SUBSCRIPTIONS 1024
#define MAX_PRESETS 32
struct profile_summary {char id[37],name[257];int active,insecure_tls,ikev2,update_available;};
struct preset_summary {char id[37],name[257],selected_name[257];int active,applied,candidate_count,delay_valid,delay_ms;};
enum ikev2_state { IKEV2_DISCONNECTED, IKEV2_WAITING, IKEV2_CONNECTED };
struct subscription_update {int total,done,succeeded,running,complete;char first_error[64];};
struct snapshot {int valid,enabled,running,network_ok,count,busy,error,ikev2_state;unsigned generation;char error_code[64],operation_error[64];char ssid[33],ssid_2g[33],ssid_5g[33];struct profile_summary profiles[MAX_PROFILES];int subscription_count;char subscriptions[MAX_SUBSCRIPTIONS][37];struct subscription_update subscription_update;struct modem_telemetry telemetry;struct info_layout layout;int preset_count;int presets_visible;struct preset_summary presets[MAX_PRESETS];char active_preset[37];};
int backend_update_subscriptions(void);
int backend_preset(const char *id);
void backend_start(void);
void backend_refresh(void);
void backend_snapshot(struct snapshot *out);
int backend_action(int enable,const char *id); /* enable=-1 activates id */
#endif
