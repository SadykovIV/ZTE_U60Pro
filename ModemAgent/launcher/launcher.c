/* Exact-profile extension of TUFormMain. Widgets, navigation and timer callbacks
 * run on the stock LVGL thread; the worker only exchanges plain snapshots. */
#define _GNU_SOURCE
#include "backend.h"
#include "vpn-model.h"
#include "vpn-view.h"
#include "display-text.h"
#include "network-name.h"
#include "esim-backend.h"
#include "page-layout.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef LAUNCHER_FORMAT_TEST
#include <unistd.h>
#include <sys/mman.h>
#include <sys/auxv.h>
#include <fcntl.h>
#include <time.h>
#endif

struct info_text { char values[INFO_ROWS][192],carrier_title[64];const char *status; };
/* Pure formatting is shared with the host tests; stock widget calls stay on the
 * LVGL thread. A valid zero is distinct from an unavailable measurement. */
static void temperature_text(char *out,size_t size,int tenths,int ru){
 unsigned magnitude=(unsigned)(tenths<0?-(int64_t)tenths:tenths);
 snprintf(out,size,"%s%u%s%u °C",tenths<0?"−":"",magnitude/10,ru?",":".",magnitude%10);
}
static void carrier_lines(char *out,size_t size,const char *bands,unsigned columns,unsigned rows){
 /* Bounded lines fit the selected card width. Truncation remains visible, while
  * the heading always retains the number of active component carriers. */
 size_t used=0,line_start=0;int line=0;
 const char *p=bands;
 while(*p&&used+5<size){
  const char *end=strstr(p," + ");size_t n=end?(size_t)(end-p):strlen(p);
  if(n>12)break; /* The backend accepts only band labels, never arbitrary text. */
  size_t separator=used>line_start?3:0;
  if(used-line_start+separator+n>columns){
   if((unsigned)line+1>=rows){if(used-line_start>columns-3)used=line_start+columns-3;if(used+4<size){memcpy(out+used,"...",3);used+=3;}break;}
   out[used++]='\n';line_start=used;line++;separator=0;
  }
  if(used+separator+n+1>=size)break;
  if(separator){memcpy(out+used," + ",3);used+=3;}
  memcpy(out+used,p,n);used+=n;
  if(!end)break;p=end+3;
 }
 out[used]=0;
}
static void capacity_text(char *out,size_t size,uint64_t used,uint64_t total,int ru,int tiles){
 const double mib=1048576.0,gib=1073741824.0;
 if(total<1073741824ULL)snprintf(out,size,"%.0f / %.0f%s%s",used/mib,total/mib,tiles?"\n":" ",ru?"МиБ":"MiB");
 else snprintf(out,size,"%.1f / %.1f%s%s",used/gib,total/gib,tiles?"\n":" ",ru?"ГиБ":"GiB");
 if(ru)for(char *p=out;*p;p++)if(*p=='.')*p=',';
}
static void quality_text(char *out,size_t size,int tenths,int nr,int ru,int tiles){
 unsigned magnitude=(unsigned)(tenths<0?-(int64_t)tenths:tenths);
 snprintf(out,size,"%s%u%s%u dB%s%s",tenths<0?"−":"",magnitude/10,ru?",":".",magnitude%10,tiles?"\n":" · ",nr?"NR":"LTE");
}
static const char *battery_status_text(int status,int ru){
 static const char *const russian[]={"Статус —","Заряжается","Разряжается","Не заряжается","Заряжена"};
 static const char *const english[]={"Status —","Charging","Discharging","Not charging","Full"};
 if(status<BATTERY_UNKNOWN||status>BATTERY_FULL)status=BATTERY_UNKNOWN;
 return ru?russian[status]:english[status];
}
static const char *info_title(unsigned id,int ru,int tiles,const struct info_text *text){
 static const char *const russian[INFO_ROWS]={"Загрузка процессора","Уровень сигнала","Тип соединения","Несущие","Температура процессора","Температура модема","Оперативная память","Хранилище /data","Время работы","Батарея","Качество сигнала · RSRQ","Сигнал / шум · SINR"};
 static const char *const english[INFO_ROWS]={"CPU usage","Signal strength","Connection type","Carriers","CPU temperature","Modem temperature","Memory usage","Storage /data","Uptime","Battery","Signal quality · RSRQ","Signal / noise · SINR"};
 static const char *const compact_ru[INFO_ROWS]={"CPU","Сигнал","Соединение","Несущие","Темп. CPU","Темп. модема","Память","Хранилище","Время работы","Батарея","RSRQ","SINR"};
 static const char *const compact_en[INFO_ROWS]={"CPU","Signal","Connection","Carriers","CPU temp.","Modem temp.","Memory","Storage","Uptime","Battery","RSRQ","SINR"};
 return id==INFO_CARRIERS?text->carrier_title:tiles?(ru?compact_ru[id]:compact_en[id]):ru?russian[id]:english[id];
}
static void format_info(const struct snapshot *s,int ru,struct info_text *out){
 static const unsigned bits[INFO_ROWS]={TELEMETRY_CPU,TELEMETRY_SIGNAL,TELEMETRY_RAT,TELEMETRY_CARRIERS,TELEMETRY_CPU_TEMP,TELEMETRY_MODEM_TEMP,TELEMETRY_MEMORY,TELEMETRY_STORAGE,TELEMETRY_UPTIME,TELEMETRY_BATTERY,TELEMETRY_RSRQ,TELEMETRY_SINR};
 int tiles=info_layout_valid(&s->layout)&&s->layout.style==INFO_STYLE_TILES;
 unsigned valid=s->telemetry.valid,stale=s->telemetry.stale&valid;
 memset(out,0,sizeof *out);
 for(int i=0;i<INFO_ROWS;i++)snprintf(out->values[i],sizeof out->values[i],"—");
 snprintf(out->carrier_title,sizeof out->carrier_title,"%s",ru?"Несущие":"Carriers");
 if(valid&TELEMETRY_CPU)snprintf(out->values[INFO_CPU],sizeof out->values[INFO_CPU],"%d%%",s->telemetry.cpu_percent);
 if(valid&TELEMETRY_SIGNAL){
  if(!strcmp(s->telemetry.signal_metric,"BARS"))snprintf(out->values[INFO_SIGNAL],sizeof out->values[INFO_SIGNAL],"%d/5",s->telemetry.signal_bars);
  else snprintf(out->values[INFO_SIGNAL],sizeof out->values[INFO_SIGNAL],tiles?"%d dBm\n%s":"%d dBm (%s)",s->telemetry.signal_dbm,s->telemetry.signal_metric);
 }
 if(valid&TELEMETRY_RAT)snprintf(out->values[INFO_NETWORK],sizeof out->values[INFO_NETWORK],"%s",s->telemetry.network_type);
 if(valid&TELEMETRY_CARRIERS){
  snprintf(out->carrier_title,sizeof out->carrier_title,"%s: %s%u%s",ru?"Несущие":"Carriers",s->telemetry.carriers_complete?"":"≥",s->telemetry.carrier_count,stale&TELEMETRY_CARRIERS?" *":"");
  carrier_lines(out->values[INFO_CARRIERS],sizeof out->values[INFO_CARRIERS],s->telemetry.carrier_bands,tiles?14:27,tiles?4:2);
  if(!out->values[INFO_CARRIERS][0])snprintf(out->values[INFO_CARRIERS],sizeof out->values[INFO_CARRIERS],"%s",s->telemetry.carrier_count?(ru?"Диапазоны недоступны":"Bands unavailable"):(ru?"Нет активных":"None active"));
 }
 if(valid&TELEMETRY_CPU_TEMP)temperature_text(out->values[INFO_CPU_TEMP],sizeof out->values[INFO_CPU_TEMP],s->telemetry.cpu_temp_tenths,ru);
 if(valid&TELEMETRY_MODEM_TEMP)temperature_text(out->values[INFO_MODEM_TEMP],sizeof out->values[INFO_MODEM_TEMP],s->telemetry.modem_temp_tenths,ru);
 if(valid&TELEMETRY_MEMORY)capacity_text(out->values[INFO_MEMORY],sizeof out->values[INFO_MEMORY],s->telemetry.memory_used,s->telemetry.memory_total,ru,tiles);
 if(valid&TELEMETRY_STORAGE)capacity_text(out->values[INFO_STORAGE],sizeof out->values[INFO_STORAGE],s->telemetry.storage_used,s->telemetry.storage_total,ru,tiles);
 if(valid&TELEMETRY_UPTIME){
  uint64_t seconds=s->telemetry.uptime;unsigned hours=(unsigned)(seconds/3600%24),minutes=(unsigned)(seconds/60%60),remainder=(unsigned)(seconds%60);
  if(seconds>=86400)snprintf(out->values[INFO_UPTIME],sizeof out->values[INFO_UPTIME],"%llu %s%s%02u:%02u:%02u",(unsigned long long)(seconds/86400),ru?"д":"d",tiles?"\n":" ",hours,minutes,remainder);
  else snprintf(out->values[INFO_UPTIME],sizeof out->values[INFO_UPTIME],"%02u:%02u:%02u",hours,minutes,remainder);
 }
 if(valid&TELEMETRY_BATTERY)snprintf(out->values[INFO_BATTERY],sizeof out->values[INFO_BATTERY],"%d%%%s%s",s->telemetry.battery_percent,tiles?"\n":" · ",battery_status_text(s->telemetry.battery_status,ru));
 if(valid&TELEMETRY_RSRQ)quality_text(out->values[INFO_RSRQ],sizeof out->values[INFO_RSRQ],s->telemetry.rsrq_tenths,s->telemetry.rsrq_is_nr,ru,tiles);
 if(valid&TELEMETRY_SINR)quality_text(out->values[INFO_SINR],sizeof out->values[INFO_SINR],s->telemetry.sinr_tenths,s->telemetry.sinr_is_nr,ru,tiles);
 for(int i=0;i<INFO_ROWS;i++)if(i!=INFO_CARRIERS&&(stale&bits[i]))strncat(out->values[i]," *",sizeof out->values[i]-strlen(out->values[i])-1);
 unsigned all=info_layout_selected(&s->layout);valid&=all;stale&=all;
 out->status=stale?(valid==all?(ru?"* данные устарели":"* stale data"):(ru?"— нет данных; * устарели":"— unavailable; * stale")):(valid==all?(ru?"Текущие показатели":"Current measurements"):(ru?"— нет данных":"— unavailable"));
}

#ifndef LAUNCHER_FORMAT_TEST
#include "abi.h"
#include "network-name-abi.h"
static const struct launcher_abi *abi;
#define F(a,r,...) ((r(*)(__VA_ARGS__))(uintptr_t)launcher_abi_address(abi,(a)))
#define P(o,n) (*(void **)((char *)(o)+(n)))
#define HIDDEN 1
#define CLICKABLE 2
#define SCROLLABLE 16
#define CHAIN_HOR 256
#define CHAIN_VER 512
#define BUBBLE 16384
static struct page_layout page_order={3,{PAGE_INFO,PAGE_VPN,PAGE_ESIM}};
static int page_count=5;
static int page_kind(int page){return page>=3&&page<=page_count?page_order.ids[page-3]:-1;}
static void *mainform,*pages[3],*dots[5],*titles[3];
static void *info_cards[INFO_MAX_SELECTED],*info_titles[INFO_MAX_SELECTED],*info_values[INFO_MAX_SELECTED],*info_status,*info_scroll;
static struct info_layout rendered_layout;static int has_rendered_layout;
static void *wifi_switch,*profile_heading,*profile_heading_plain,*profile_scroll,*status_hint;
static void *preset_heading;
static void *preset_cards[MAX_PRESETS],*preset_labels[MAX_PRESETS],*preset_pings[MAX_PRESETS],*preset_marks[MAX_PRESETS];
static int preset_tiles_created;
static void *profile_cards[VPN_LIST_ROWS],*profile_labels[VPN_LIST_ROWS],*profile_marks[VPN_LIST_ROWS];
static void *profiles_above,*profiles_below,*profiles_above_label,*profiles_below_label,*notice,*confirm,*confirm_title,*confirm_name,*confirm_hint,*confirm_yes,*confirm_no;
static char rendered_profile_ids[MAX_PROFILES][37];
static int rendered_profile_count=-1,rendered_profile_offset=-1,profile_scroll_bottom,rendered_preset_group=-1;
static void *esim_target_buttons[2],*esim_target_labels[2];
static void *esim_scope,*esim_cards[3],*esim_labels[3],*esim_marks[3],*esim_prev,*esim_next,*esim_prev_label,*esim_next_label,*esim_notice,*esim_refresh_label;
static void *esim_confirm,*esim_confirm_title,*esim_confirm_name,*esim_confirm_hint,*esim_yes,*esim_no;
static struct esim_snapshot esim_shown;static unsigned esim_generation=(unsigned)-1,esim_selected_generation;
static int esim_offset;static char esim_selected_id[21],esim_selected_name[129];
static void *allocs[181+3*VPN_LIST_ROWS+4*MAX_PRESETS],*timer;static int nalloc,current=1,offset,last_language=-1;
static struct snapshot shown;static unsigned last_generation=(unsigned)-1;
static int pending_wifi=-1;
static char selected_id[37],selected_name[257];
static int tr_ru(void){return *(int*)abi->language==2;}
static const char *tr(const char *ru,const char *en){return tr_ru()?ru:en;}
static void pos(void *o,int x,int y){F(0x537450,void,void*,int,int)(o,x,y);}
static void size(void *o,int w,int h){F(0x5382b4,void,void*,int,int)(o,w,h);}
static void flag(void *o,unsigned f,int on){F(on?0x42e3c0:0x42e4f4,void,void*,unsigned)(P(o,8),f);}
static void color(void *o,int offset,int text){unsigned char *p=(void*)(uintptr_t)(abi->palette+offset);F(text?0x52f904:0x53793c,void,void*,int,int,int,int)(o,p[0],p[1],p[2],255);}
static void text_rgb(void *o,int r,int g,int b){F(0x52f904,void,void*,int,int,int,int)(o,r,g,b,255);}
static void ping_text(void *o,int ms){
 if(ms<=100)text_rgb(o,74,197,122);
 else if(ms<=250)text_rgb(o,232,184,72);
 else text_rgb(o,238,100,92);
}
static void *objmem(size_t n){void *p=calloc(1,n);if(!p||nalloc>=(int)(sizeof allocs/sizeof allocs[0]))_exit(70);allocs[nalloc++]=p;return p;}
static void text(void *o,const char *s){struct{const char *p;size_t n;size_t cap;size_t pad;}str={s,strlen(s),strlen(s),0};F(0x52fa80,void,void*,void*,int)(o,&str,0);}
static void *label(void *p,int x,int y,int w,int h,int font,const char *s){
 void *o=objmem(80);struct{const char *p;size_t n;size_t cap;size_t pad;}str={"",0,0,0};
 F(0x52fcc4,void,void*,void*,void*,int)(o,p,&str,0);pos(o,x,y);size(o,w,h);
 F(0x52fa04,void,void*,int)(o,font);F(0x52f73c,void,void*,int)(o,0);color(o,24,1);text(o,s);flag(o,CLICKABLE|SCROLLABLE,0);return o;
}
static void *panel(void *p,int x,int y,int w,int h,int card){
 void *o=objmem(48);F(0x533dcc,void,void*,void*,int)(o,p,-1);pos(o,x,y);size(o,w,h);flag(o,SCROLLABLE,0);flag(o,CHAIN_HOR|BUBBLE,1);
 if(card){color(o,12,0);F(0x537868,void,void*,int)(o,12);}return o;
}
static void update_dots(void *form,int page){
 if(form!=mainform||!dots[4]){F(0x4bc1d0,void,void*,int)(form,page);return;}
 current=page;
 for(int i=0;i<5;i++){int active=i==page-1;flag(dots[i],HIDDEN,i>=page_count);pos(dots[i],156-8*(page_count-1)+16*i,active?439:440);size(dots[i],active?8:6,active?8:6);F(0x537868,void,void*,int)(dots[i],active?4:3);color(dots[i],active?168:172,0);}
}
static void goto_page(int page,int anim){
 if(!mainform)return;if(page<1)page=1;if(page>page_count)page=page_count;
 *((unsigned char*)mainform+840)=page;update_dots(mainform,page);F(0x538080,void,void*,int,int)(P(mainform,88),(page-1)*320,anim);
 if(page_kind(page)==PAGE_INFO||page_kind(page)==PAGE_VPN)backend_refresh();if(page_kind(page)==PAGE_ESIM)esim_refresh();
}
static void apply_pages(void){
 struct page_layout next;page_layout_read(&next);
 if(!memcmp(&next,&page_order,sizeof next))return;
 int kind=page_kind(current),target=current<=2?current:1;
 page_order=next;page_count=2+page_order.count;
 for(int id=0;id<3;id++)flag(pages[id],HIDDEN,1);
 for(int i=0;i<page_order.count;i++){int id=page_order.ids[i];pos(pages[id],(i+2)*320,0);flag(pages[id],HIDDEN,0);if(id==kind)target=i+3;}
 if(page_kind(target)!=PAGE_ESIM)esim_selected_id[0]=0;
 goto_page(target,0);
}
static void scroll_release(void *form){
 if(form!=mainform){F(0x4bd9ec,void,void*)(form);return;}
 void *indev=F(0x42a8c0,void*,void)();if(!indev)return;
 /* A vertical gesture belongs to its viewport. Do not cancel its throw
  * vector or let the stock horizontal release callback change the page. */
 void *scrolling=F(0x42ad14,void*,void*)(indev);
 if((F(0x42ace8,unsigned,void*)(indev)&12)||(info_scroll&&scrolling==P(info_scroll,8))||(profile_scroll&&scrolling==P(profile_scroll,8)))return;
 *(uint32_t*)((char*)indev+36)=0;
 int x=(int16_t)F(0x5384a0,int,void*)(P(form,88));int old=*((unsigned char*)form+840);int delta=x-(old-1)*320;
 int target=old+(delta>24)-(delta< -24);goto_page(target,1);
}
static void render(void);
static void ensure_preset_tiles(int count);
static void *button(void *parent,int x,int y,int w,int h,int id,void **caption);
/* The same SwitchButton used by TUSettingSwitchButton in the Wi-Fi menu. */
static void wifi_changed(int enabled,void *unused){
 (void)unused;
 if(shown.valid&&!shown.busy&&backend_action(enabled,NULL))pending_wifi=!!enabled;
 backend_snapshot(&shown);render();
}
static void ensure_preset_tiles(int count){
 if(count<0)count=0;if(count>MAX_PRESETS)count=MAX_PRESETS;
 for(int i=preset_tiles_created;i<count;i++){
  preset_cards[i]=button(profile_scroll,14,VPN_SECTION_HEADING_HEIGHT+i*VPN_PROFILE_STEP,292,VPN_PROFILE_HEIGHT,VPN_PRESET_EVENT_BASE+i,&preset_labels[i]);
  pos(preset_labels[i],18,8);size(preset_labels[i],258,44);F(0x52fa04,void,void*,int)(preset_labels[i],17);F(0x52f73c,void,void*,int)(preset_labels[i],1);
  preset_pings[i]=label(preset_cards[i],220,4,60,18,12,"");flag(preset_pings[i],HIDDEN,1);
  preset_marks[i]=panel(preset_cards[i],0,8,5,44,0);color(preset_marks[i],100,0);
  flag(preset_cards[i],HIDDEN,1);
 }
 if(count>preset_tiles_created)preset_tiles_created=count;
}
static void clicked(void *event){
 int id=(int)(intptr_t)F(0x429128,void*,void*)(event);
 if(id>=VPN_PROFILE_EVENT_BASE&&id<VPN_PROFILE_EVENT_BASE+VPN_LIST_ROWS){
  if(shown.busy)return;
  int i=offset+id-VPN_PROFILE_EVENT_BASE;
  if(vpn_can_activate(&shown,i)){snprintf(selected_id,sizeof selected_id,"%s",shown.profiles[i].id);snprintf(selected_name,sizeof selected_name,"%s",shown.profiles[i].name);}
  backend_snapshot(&shown);render();return;
 }
 if(id>=VPN_PRESET_EVENT_BASE&&id<VPN_PRESET_EVENT_BASE+MAX_PRESETS){
  if(shown.busy)return;
  int i=id-VPN_PRESET_EVENT_BASE;
  if(i<shown.preset_count&&backend_preset(shown.presets[i].id))backend_snapshot(&shown);
  render();return;
 }
 if(id>=60){
  if(esim_shown.busy)return;
  if(id>=60&&id<63){int i=esim_offset+id-60;if(esim_shown.valid&&esim_shown.can_enable&&i<esim_shown.count){snprintf(esim_selected_id,sizeof esim_selected_id,"%s",esim_shown.profiles[i].iccid);snprintf(esim_selected_name,sizeof esim_selected_name,"%s",esim_shown.profiles[i].name);esim_selected_generation=esim_shown.generation;}}
  else if(id==70){esim_offset-=3;if(esim_offset<0)esim_offset=0;}
  else if(id==71&&esim_offset+3<esim_shown.count)esim_offset+=3;
  else if(id==80&&esim_selected_id[0]){if(!esim_enable(esim_selected_id,esim_selected_generation))esim_refresh();esim_selected_id[0]=0;}
  else if(id==81)esim_selected_id[0]=0;
  else if(id==83||id==84){esim_selected_id[0]=0;esim_offset=0;esim_select_target((unsigned)(id-83));}
  else if(id==82){esim_selected_id[0]=0;esim_refresh();}
  esim_snapshot(&esim_shown);render();return;
 }
 if(shown.busy)return;
 if(id==20){offset-=VPN_LIST_ROWS;if(offset<0)offset=0;profile_scroll_bottom=1;}
 else if(id==21&&offset+VPN_LIST_ROWS<shown.count)offset+=VPN_LIST_ROWS;
 else if(id==30&&selected_id[0]){if(backend_action(-1,selected_id))selected_id[0]=0;}
 else if(id==31)selected_id[0]=0;
 backend_snapshot(&shown);render();
}
static void *button(void *parent,int x,int y,int w,int h,int id,void **caption){
 void *o=panel(parent,x,y,w,h,1);flag(o,CLICKABLE,1);
 F(0x4291a0,void*,void*,void(*)(void*),int,void*)(P(o,8),clicked,7,(void*)(intptr_t)id);
 *caption=label(o,12,10,w-24,h-14,19,"");return o;
}
static const char *esim_stage(void){
 const char *s=esim_shown.stage;
 if(!strcmp(s,"radio_offline"))return tr("Автономный режим...","Entering flight mode...");
 if(!strcmp(s,"radio_online"))return tr("Включение радио...","Restoring radio...");
 if(!strcmp(s,"reading_modem"))return tr("Проверка SIM модемом...","Checking modem SIM...");
 if(!strcmp(s,"enabling_profile")||!strcmp(s,"enabling"))return tr("Переключение профиля...","Switching profile...");
 return tr("Чтение карты / проверка...","Reading card / checking...");
}
static const char *sim_card_status(const struct esim_snapshot *s,int ru){
 if(s->busy)return ru?"Проверка SIM-карты...":"Checking SIM card...";
 if(s->valid)return !strcmp(s->target,"internal-euicc-slot2")?(ru?"Внутренняя eUICC":"Internal eUICC"):(ru?"eUICC в SIM-слоте":"eUICC in SIM slot");
 if(s->error)return ru?"Тип SIM-карты не определён":"SIM card type unknown";
 if(s->ordinary)return ru?"Обычная SIM · eSIM недоступно":"Ordinary SIM · eSIM unavailable";
 if(s->discovered&&!s->error)return s->targets?(ru?"Выберите eUICC":"Choose an eUICC"):(ru?"eUICC не обнаружена":"No eUICC confirmed");
 return ru?"Проверьте SIM-карту":"Check the SIM card";
}
static void render_esim(void){
 text(titles[2],"SIM");text(esim_scope,sim_card_status(&esim_shown,tr_ru()));
 for(unsigned i=0;i<2;i++){
  flag(esim_target_buttons[i],HIDDEN,!(esim_shown.targets&(1u<<i)));flag(esim_target_buttons[i],CLICKABLE,!esim_shown.busy);
  text(esim_target_labels[i],i?tr("Внутренняя","Internal"):tr("SIM-слот","SIM slot"));
 }

 if(esim_offset>=esim_shown.count)esim_offset=0;
 for(int i=0;i<3;i++){
  int idx=esim_offset+i;flag(esim_cards[i],HIDDEN,!esim_shown.cached||idx>=esim_shown.count);
  flag(esim_cards[i],CLICKABLE,esim_shown.valid&&esim_shown.can_enable&&!esim_shown.busy);
  if(idx<esim_shown.count){char name[1024],caption[1152];struct esim_profile *p=&esim_shown.profiles[idx];const char *tail=p->iccid+strlen(p->iccid)-4;
   display_text_name(p->name,name,sizeof name);
   snprintf(caption,sizeof caption,"%s\n%s · ...%s",name,!esim_shown.valid?tr("Сохранённый список","Saved list"):p->enabled?tr("Активен","Active"):esim_shown.can_enable?tr("Выбрать","Select"):tr("Выключен","Disabled"),tail);text(esim_labels[i],caption);flag(esim_marks[i],HIDDEN,!p->enabled||!esim_shown.valid);
  }
 }
 flag(esim_prev,HIDDEN,esim_shown.count<=3||!esim_shown.cached);flag(esim_next,HIDDEN,esim_shown.count<=3||!esim_shown.cached);
 text(esim_prev_label,tr("Назад","Previous"));text(esim_next_label,tr("Далее","Next"));
 text(esim_refresh_label,tr("Обновить","Refresh"));
 const char *error_text=!strcmp(esim_shown.error_code,"esim_slot_not_selected")?tr("Выберите эту SIM для сети","Select this SIM for mobile data"):!strcmp(esim_shown.error_code,"radio_restore_failed")?tr("Радио не включилось.\nПроверьте связь в приложении","Radio did not resume.\nCheck the modem in the app"):!strcmp(esim_shown.error_code,"card_power_restore_failed")?tr("Включение SIM не подтверждено.\nПерезагрузите модем","SIM power was not confirmed.\nRestart the modem"):!strcmp(esim_shown.error_code,"card_reset_failed")?tr("Перезапуск SIM не подтверждён.\nОбновите и проверьте профиль","SIM restart was not confirmed.\nRefresh and check the profile"):!strcmp(esim_shown.error_code,"card_cleanup_unknown")?tr("Состояние SIM неизвестно.\nПерезагрузите модем","SIM channel state unknown.\nRestart the modem"):!strcmp(esim_shown.error_code,"card_busy")?tr("Доступ к SIM заблокирован.\nНет операций — перезапустите","SIM access is locked.\nIf idle, restart the modem"):!strcmp(esim_shown.error_code,"card_not_ready")?tr("SIM ещё не готова.\nПодождите и обновите список","SIM is not ready yet.\nWait and refresh the list"):!strcmp(esim_shown.error_code,"card_open_rejected")?tr("SIM отклонила чтение.\nПодождите и обновите список","SIM rejected the read.\nWait and refresh the list"):esim_shown.mutation_failed?tr("Переключение не подтверждено.\nОбновите и проверьте профиль","Switch was not confirmed.\nRefresh and check the profile"):!strcmp(esim_shown.error_code,"esim_busy")?tr("Карта занята другим запросом.\nОбновите после его завершения","Card busy with another request.\nRefresh after it finishes"):!strcmp(esim_shown.error_code,"snapshot_cleanup_failed")?tr("Чтение карты не завершено.\nНажмите «Обновить»","Card read did not finish.\nTap Refresh"):tr("Не удалось обновить список.\nНажмите «Обновить»","Could not refresh the list.\nTap Refresh");
 text(esim_notice,esim_shown.busy?esim_stage():esim_shown.error?error_text:esim_shown.ordinary?tr("Профили eSIM недоступны","eSIM profiles unavailable"):!esim_shown.valid?(esim_shown.discovered?(esim_shown.targets?tr("Выберите карту выше","Choose a card above"):tr("eUICC не обнаружена","No eUICC confirmed")):tr("Ожидание агента eSIM","Waiting for eSIM agent")):!esim_shown.count?tr("На карте нет профилей","No profiles on card"):esim_shown.verified?tr("SIM перечитана модемом","Modem SIM verified"):esim_shown.can_enable?tr("Нажмите профиль для выбора","Tap a profile to select"):tr("Для смены выберите эту SIM\nдля сети; нужна поддержка ПО","Switching needs this SIM selected\nfor data and supported firmware"));
 int active=0;for(int i=0;i<esim_shown.count;i++)if(!strcmp(esim_shown.profiles[i].iccid,esim_selected_id))active=esim_shown.profiles[i].enabled;
 flag(esim_confirm,HIDDEN,!esim_shown.valid||!esim_shown.can_enable||!esim_selected_id[0]);text(esim_confirm_title,active?tr("Перечитать SIM?","Reread this SIM?"):tr("Выбрать профиль?","Select this profile?"));
 char selected_name_text[1024];display_text_name(esim_selected_name,selected_name_text,sizeof selected_name_text);
 text(esim_confirm_name,selected_name_text);text(esim_confirm_hint,tr("Связь прервётся: автономный\nрежим, затем радио включится","Mobile data will pause: flight\nmode, then radio resumes"));
 text(esim_yes,active?tr("Перечитать","Reread"):tr("Выбрать","Select"));text(esim_no,tr("Отмена","Cancel"));esim_generation=esim_shown.generation;
}
static void render(void){
 render_esim();
 struct info_text info;format_info(&shown,tr_ru(),&info);
 text(titles[0],tr("О модеме","About modem"));text(info_status,info.status);
 struct info_layout layout=shown.layout;if(!info_layout_valid(&layout))info_layout_default(&layout);
 int changed=!has_rendered_layout||memcmp(&layout,&rendered_layout,sizeof layout);
 struct info_slot slots[INFO_MAX_SELECTED];unsigned count=info_layout_slots(&layout,slots);
 if(changed)F(0x5380bc,void,void*,int,int)(info_scroll,0,0);
 for(unsigned i=0;i<INFO_MAX_SELECTED;i++){
  flag(info_cards[i],HIDDEN,i>=count);if(i>=count)continue;
  unsigned id=slots[i].metric;int carrier=id==INFO_CARRIERS;
  int tiles=layout.style==INFO_STYLE_TILES;
  if(changed){
   pos(info_cards[i],slots[i].x,slots[i].y);size(info_cards[i],slots[i].width,slots[i].height);
   pos(info_titles[i],tiles?10:12,tiles?8:3);size(info_titles[i],tiles?121:268,19);
   pos(info_values[i],tiles?10:12,tiles?30:23);size(info_values[i],tiles?121:268,tiles?70:carrier?40:24);
   F(0x52fa04,void,void*,int)(info_values[i],tiles?(carrier?16:17):(carrier?17:19));
  }
  text(info_titles[i],info_title(id,tr_ru(),tiles,&info));text(info_values[i],info.values[id]);
 }
 if(changed){F(0x5380bc,void,void*,int,int)(info_scroll,0,0);rendered_layout=layout;has_rendered_layout=1;}
 if(!shown.busy)pending_wifi=-1;
 F(0x534c14,void,void*,int)(wifi_switch,shown.busy&&pending_wifi>=0?pending_wifi:shown.enabled);
 flag(wifi_switch,CLICKABLE,shown.valid&&!shown.busy);
 F(shown.busy||!shown.valid?0x42e660:0x42e67c,void,void*,unsigned)(P(wifi_switch,8),128);
 text(notice,vpn_display_status(&shown,tr_ru()));
 const char *hint=vpn_display_hint(&shown,tr_ru());
 flag(status_hint,HIDDEN,!hint);text(status_hint,hint?hint:"");
 int preset_group=shown.preset_count>0&&shown.presets_visible;
 if(preset_group){
  ensure_preset_tiles(shown.preset_count);
  for(int i=0;i<MAX_PRESETS;i++){
   if(i>=shown.preset_count){if(preset_cards[i])flag(preset_cards[i],HIDDEN,1);continue;}
   const struct preset_summary *preset=&shown.presets[i];
   char name[1024],caption[1600];
   display_text_name(preset->name,name,sizeof name);
   if(preset->active&&!preset->applied){
    snprintf(caption,sizeof caption,"%s · %s",name,tr("Примените в программе","Apply in the app"));
    size(preset_labels[i],258,44);flag(preset_pings[i],HIDDEN,1);
   }else{
    snprintf(caption,sizeof caption,"%s",name);
    if(preset->active&&preset->delay_valid){
     size(preset_labels[i],196,44);
     char ping[32];snprintf(ping,sizeof ping,"%d ms",preset->delay_ms);
     text(preset_pings[i],ping);ping_text(preset_pings[i],preset->delay_ms);flag(preset_pings[i],HIDDEN,0);
    }else{
     size(preset_labels[i],258,44);flag(preset_pings[i],HIDDEN,1);
    }
   }
   text(preset_labels[i],caption);
   flag(preset_cards[i],HIDDEN,0);
   flag(preset_marks[i],HIDDEN,!preset->active);
   flag(preset_cards[i],CLICKABLE,preset->candidate_count>0&&!shown.busy&&!(preset->active&&shown.enabled&&!preset->applied));
  }
  char preset_heading_text[96];
  snprintf(preset_heading_text,sizeof preset_heading_text,"%s · %d",tr("VPN пресеты","VPN presets"),shown.preset_count);
  text(preset_heading,preset_heading_text);
 }else{
  for(int i=0;i<MAX_PRESETS;i++)if(preset_cards[i])flag(preset_cards[i],HIDDEN,1);
  text(preset_heading,"");
 }
 flag(preset_heading,HIDDEN,!preset_group);
 int profile_base=preset_group?VPN_SECTION_HEADING_HEIGHT+shown.preset_count*VPN_PROFILE_STEP:0;
 int row_offset=preset_group?profile_base+VPN_SECTION_HEADING_HEIGHT:0;
 int hint_height=hint?VPN_STATUS_HINT_HEIGHT:0;
 int viewport_height=(preset_group?VPN_VIEWPORT_HEIGHT:VPN_VIEWPORT_HEIGHT_PLAIN)-hint_height;
 if(preset_group){
  pos(preset_heading,16,0);pos(profile_heading,16,profile_base);
  pos(profile_scroll,0,VPN_VIEWPORT_Y+hint_height);
 }else{
  pos(profile_heading_plain,16,52+hint_height);
  pos(profile_scroll,0,VPN_VIEWPORT_Y_PLAIN+hint_height);
 }
 size(profile_scroll,320,viewport_height);
 flag(profile_heading,HIDDEN,!preset_group);
 flag(profile_heading_plain,HIDDEN,preset_group);
 int group_changed=rendered_preset_group!=preset_group;rendered_preset_group=preset_group;
 int list_changed=rendered_profile_count!=shown.count||group_changed;
 for(int i=0;!list_changed&&i<shown.count;i++)if(strcmp(rendered_profile_ids[i],shown.profiles[i].id))list_changed=1;
 if(list_changed){offset=0;profile_scroll_bottom=0;rendered_profile_count=shown.count;for(int i=0;i<shown.count;i++)memcpy(rendered_profile_ids[i],shown.profiles[i].id,37);}
 struct vpn_list_window window=vpn_list_window(shown.count,offset);offset=window.first;
 char heading[96];
 if(shown.count>VPN_LIST_ROWS)snprintf(heading,sizeof heading,"%s · %d–%d/%d",tr("Профили","Profiles"),offset+1,offset+window.count,shown.count);
 else snprintf(heading,sizeof heading,"%s · %d",tr("Профили","Profiles"),shown.count);
 text(preset_group?profile_heading:profile_heading_plain,heading);
 for(int i=0;i<VPN_LIST_ROWS;i++){int idx=offset+i;flag(profile_cards[i],HIDDEN,i>=window.count);flag(profile_cards[i],CLICKABLE,i<window.count&&vpn_can_activate(&shown,idx));if(i<window.count){char name[1024],caption[1056];pos(profile_cards[i],14,row_offset+vpn_list_row_y(window,i));display_text_name(shown.profiles[idx].name,name,sizeof name);snprintf(caption,sizeof caption,"%s%s",shown.profiles[idx].ikev2?"IKEv2 · ":"",name);text(profile_labels[i],caption);flag(profile_marks[i],HIDDEN,!shown.profiles[idx].active);}}
 flag(profiles_above,HIDDEN,!offset);flag(profiles_below,HIDDEN,!vpn_list_has_more(window));
 flag(profiles_above,CLICKABLE,!shown.busy);flag(profiles_below,CLICKABLE,!shown.busy);
 pos(profiles_above,14,row_offset);
 pos(profiles_below,14,row_offset+vpn_list_row_y(window,window.count));
 text(profiles_above_label,tr("Профили выше","Earlier profiles"));text(profiles_below_label,tr("Профили ниже","More profiles"));
 if(list_changed||rendered_profile_offset!=offset){int total=row_offset+vpn_list_height(window);int y=profile_scroll_bottom?total-viewport_height:0;if(y<0)y=0;F(0x5380bc,void,void*,int,int)(profile_scroll,y,0);rendered_profile_offset=offset;profile_scroll_bottom=0;}
 int selected_insecure=0,selected_ikev2=0,selected_exists=0;
 for(int i=0;i<shown.count;i++){if(!strcmp(shown.profiles[i].id,selected_id)){selected_exists=1;snprintf(selected_name,sizeof selected_name,"%s",shown.profiles[i].name);selected_insecure=shown.profiles[i].insecure_tls;selected_ikev2=shown.profiles[i].ikev2;if(!vpn_can_activate(&shown,i))selected_id[0]=0;}}
 if(!selected_exists)selected_id[0]=0;
 char selected_name_text[1024];display_text_name(selected_name,selected_name_text,sizeof selected_name_text);
 flag(confirm,HIDDEN,!selected_id[0]);text(confirm_title,tr("Подключить профиль?","Connect this profile?"));text(confirm_name,selected_name_text);text(confirm_hint,selected_ikev2?tr("Подтвердите push на телефоне\nИнтернет работает через LTE","Approve push on your phone\nInternet continues via LTE"):selected_insecure?tr("VPN переподключится\nTLS: проверка выключена","VPN will reconnect\nTLS verification is off"):tr("VPN переподключится","VPN will reconnect"));text(confirm_yes,tr("Подключиться","Connect"));text(confirm_no,tr("Отмена","Cancel"));
 last_generation=shown.generation;last_language=tr_ru();
}
static void tick(void *unused){
 (void)unused;if(!mainform||*(unsigned char*)abi->modal)return;
 apply_pages();
 int fd=open("/tmp/zte-launcher/page",O_RDONLY|O_NOFOLLOW|O_CLOEXEC);if(fd>=0){
  char name[16]={0};ssize_t n=read(fd,name,sizeof name-1);close(fd);unlink("/tmp/zte-launcher/page");
  if(n==1&&name[0]>='1'&&name[0]<='0'+page_count)goto_page(name[0]-'0',0);
  else if(n>0){
   if(!strcmp(name,"home"))goto_page(1,0);
   const char *const names[]={"info","vpn","esim"};
   for(int i=0;i<page_order.count;i++)if(!strcmp(name,names[page_order.ids[i]])){goto_page(i+3,0);break;}
  }
 }
 unsigned old_stale=shown.telemetry.stale,old_valid=shown.telemetry.valid;
 esim_snapshot(&esim_shown);backend_snapshot(&shown);if(esim_shown.generation!=esim_generation||shown.generation!=last_generation||shown.telemetry.stale!=old_stale||shown.telemetry.valid!=old_valid||tr_ru()!=last_language)render();
 /* Periodic updates read telemetry/VPN only. Card reads are explicit:
  * eSIM entry, a refresh button, or the existing post-mutation verification. */
 static unsigned ticks;if(++ticks%10==0&&current>=3&&page_kind(current)!=PAGE_ESIM&& !*(unsigned char*)abi->modal&&F(0x538658,int,void*)(mainform))backend_refresh();
}
static void destroy(void *form){
 if(form==mainform){
  if(timer){F(0x481540,void,void*)(timer);timer=NULL;}
  mainform=NULL;memset(dots,0,sizeof dots);
  for(int i=nalloc-1;i>=0;i--){void *o=allocs[i];F((uintptr_t)P(P(o,0),0),void,void*)(o);free(o);}nalloc=0;
 }
 F(0x4b7ffc,void,void*)(form);
}
static void create(void *form){
 F(0x4bd900,void,void*)(form);if(mainform==form)return;
 mainform=form;current=1;offset=0;esim_offset=0;esim_selected_id[0]=0;selected_id[0]=0;has_rendered_layout=0;rendered_profile_count=-1;rendered_profile_offset=-1;profile_scroll_bottom=0;rendered_preset_group=-1;
 void *parent=P(form,88);
 pages[0]=panel(parent,640,0,320,432,0);pages[1]=panel(parent,960,0,320,432,0);pages[2]=panel(parent,1280,0,320,432,0);
 titles[0]=label(pages[0],16,12,288,34,24,"");info_status=label(pages[0],16,50,288,20,14,"");
 info_scroll=panel(pages[0],0,INFO_VIEWPORT_Y,320,INFO_VIEWPORT_HEIGHT,0);
 flag(info_scroll,CLICKABLE|SCROLLABLE|CHAIN_HOR,1);flag(info_scroll,CHAIN_VER|BUBBLE,0);
 /* Verified profile LVGL functions: vertical-only content, horizontal chaining. */
 F(0x433198,void,void*,unsigned)(P(info_scroll,8),12);F(0x433134,void,void*,unsigned)(P(info_scroll,8),3);
 for(int i=0;i<INFO_MAX_SELECTED;i++){
  info_cards[i]=panel(info_scroll,14,0,292,48,1);flag(info_cards[i],CLICKABLE,0);
  info_titles[i]=label(info_cards[i],12,3,268,19,14,"");info_values[i]=label(info_cards[i],12,23,268,24,19,"");
 }
 notice=label(pages[1],16,12,230,28,18,"");status_hint=label(pages[1],16,40,288,20,14,"");
 wifi_switch=objmem(56);F(0x534a94,void,void*,void*)(wifi_switch,pages[1]);
 size(wifi_switch,45,24);pos(wifi_switch,258,15);flag(wifi_switch,SCROLLABLE,0);flag(wifi_switch,CHAIN_HOR|BUBBLE,1);
 F(0x534c08,void,void*,void(*)(int,void*),void*)(wifi_switch,wifi_changed,NULL);
 profile_heading_plain=label(pages[1],16,52,288,20,14,"");
 profile_scroll=panel(pages[1],0,VPN_VIEWPORT_Y,320,VPN_VIEWPORT_HEIGHT,0);
 flag(profile_scroll,CLICKABLE|SCROLLABLE|CHAIN_HOR,1);flag(profile_scroll,CHAIN_VER|BUBBLE,0);
 F(0x433198,void,void*,unsigned)(P(profile_scroll,8),12);F(0x433134,void,void*,unsigned)(P(profile_scroll,8),3);
 profile_heading=label(profile_scroll,16,0,288,20,14,"");flag(profile_heading,HIDDEN,1);
 preset_heading=label(profile_scroll,16,0,288,20,14,"");flag(preset_heading,HIDDEN,1);
 preset_tiles_created=0;memset(preset_cards,0,sizeof preset_cards);memset(preset_labels,0,sizeof preset_labels);memset(preset_pings,0,sizeof preset_pings);memset(preset_marks,0,sizeof preset_marks);
 profiles_above=button(profile_scroll,14,0,292,VPN_LIST_MORE_HEIGHT,20,&profiles_above_label);
 for(int i=0;i<VPN_LIST_ROWS;i++){profile_cards[i]=button(profile_scroll,14,VPN_PROFILE_STEP*i,292,VPN_PROFILE_HEIGHT,VPN_PROFILE_EVENT_BASE+i,&profile_labels[i]);pos(profile_labels[i],18,8);size(profile_labels[i],258,44);F(0x52fa04,void,void*,int)(profile_labels[i],17);F(0x52f73c,void,void*,int)(profile_labels[i],1);profile_marks[i]=panel(profile_cards[i],0,8,5,44,0);color(profile_marks[i],100,0);}
 profiles_below=button(profile_scroll,14,VPN_LIST_ROWS*VPN_PROFILE_STEP,292,VPN_LIST_MORE_HEIGHT,21,&profiles_below_label);
 confirm=panel(pages[1],8,126,304,247,0);confirm_title=label(confirm,8,14,288,32,22,"");confirm_name=label(confirm,8,57,288,70,20,"");confirm_hint=label(confirm,8,130,288,44,14,"");
 F(0x52f73c,void,void*,int)(confirm_name,1);
 button(confirm,6,186,146,48,30,&confirm_yes);button(confirm,158,186,140,48,31,&confirm_no);
 titles[2]=label(pages[2],16,12,144,34,24,"SIM");button(pages[2],178,8,128,38,82,&esim_refresh_label);esim_scope=label(pages[2],16,49,288,26,16,"");
 for(unsigned i=0;i<2;i++){esim_target_buttons[i]=button(pages[2],14+152*i,76,140,34,83+i,&esim_target_labels[i]);pos(esim_target_labels[i],8,5);size(esim_target_labels[i],124,24);F(0x52fa04,void,void*,int)(esim_target_labels[i],16);}
 for(int i=0;i<3;i++){esim_cards[i]=button(pages[2],14,116+66*i,292,60,60+i,&esim_labels[i]);pos(esim_labels[i],16,5);size(esim_labels[i],264,54);F(0x52fa04,void,void*,int)(esim_labels[i],16);F(0x52f73c,void,void*,int)(esim_labels[i],1);esim_marks[i]=panel(esim_cards[i],0,8,5,46,0);color(esim_marks[i],100,0);}
 esim_prev=button(pages[2],14,320,140,40,70,&esim_prev_label);esim_next=button(pages[2],166,320,140,40,71,&esim_next_label);esim_notice=label(pages[2],16,371,288,58,16,"");
 esim_confirm=panel(pages[2],8,99,304,260,0);esim_confirm_title=label(esim_confirm,8,14,288,32,22,"");esim_confirm_name=label(esim_confirm,8,56,288,60,20,"");esim_confirm_hint=label(esim_confirm,8,125,288,55,16,"");
 F(0x52f73c,void,void*,int)(esim_confirm_name,1);
 button(esim_confirm,6,198,146,48,80,&esim_yes);button(esim_confirm,158,198,140,48,81,&esim_no);
 dots[0]=P(form,848);dots[1]=P(form,856);dots[2]=label(form,0,0,8,8,12,"");dots[3]=label(form,0,0,8,8,12,"");dots[4]=label(form,0,0,8,8,12,"");update_dots(form,1);
 page_order=(struct page_layout){255,{0}};page_count=2;apply_pages();
 backend_start();esim_start();esim_snapshot(&esim_shown);backend_snapshot(&shown);render();
 timer=F(0x481428,void*,void(*)(void*),unsigned,void*)(tick,500,NULL);
 int fd=open("/tmp/zte-launcher/ready",O_WRONLY|O_CREAT|O_TRUNC|O_NOFOLLOW,0600);if(fd>=0){dprintf(fd,"%ld\n",(long)getpid());close(fd);}
 fprintf(stderr,"launcher: configured native pages created\n");
}
static int hook(uintptr_t addr,uintptr_t before,void *after){
 if(*(uintptr_t*)addr!=before)return -1;uintptr_t page=addr&~(uintptr_t)4095;
 if(mprotect((void*)page,4096,PROT_READ|PROT_WRITE))return -1;*(void**)addr=after;return mprotect((void*)page,4096,PROT_READ);
}
static uintptr_t read_pointer(uintptr_t address){return *(uintptr_t*)address;}
static uint32_t read_word(uintptr_t address){return *(uint32_t*)address;}
static network_name_getter network_full,network_short;
static int registered_network_name(void *form,uint32_t *out){
 (void)form;
 network_name_read(out,NETWORK_NAME_WIDE_CAPACITY,network_full,network_short);
 return 1;
}
__attribute__((constructor)) static void init(void){
 if(!getenv("ZTE_LAUNCHER"))return;unsetenv("LD_PRELOAD");unsetenv("ZTE_LAUNCHER");
 const char *network_gate=getenv("ZTE_LAUNCHER_NETWORK_NAME_B31");
 int registered_name=network_gate&&!strcmp(network_gate,"1");
 unsetenv("ZTE_LAUNCHER_NETWORK_NAME_B31");
 abi=launcher_abi_select(getauxval(AT_PHDR),getauxval(AT_ENTRY),read_pointer,read_word);
 /* The wrapper checks the full UI hash. Every address below comes from that
  * profile; all five slots and instruction checks must pass before any write. */
 if(!launcher_abi_valid(abi,read_pointer,read_word)){abi=NULL;return;}
 registered_name=registered_name&&!strcmp(abi->name,"b31")&&network_name_abi_valid(read_pointer,read_word);
 void *callbacks[5]={create,scroll_release,update_dots,destroy,destroy};
 for(size_t i=0;i<5;i++)if(hook(abi->hooks[i].slot,abi->hooks[i].target,callbacks[i]))_exit(71);
 if(registered_name){
  network_full=(network_name_getter)read_pointer(NETWORK_NAME_FULL_GETTER_SLOT);
  network_short=(network_name_getter)read_pointer(NETWORK_NAME_SHORT_GETTER_SLOT);
  for(size_t i=0;i<sizeof network_name_hooks/sizeof network_name_hooks[0];i++)
   if(hook(network_name_hooks[i].slot,network_name_hooks[i].target,registered_network_name))_exit(71);
  fprintf(stderr,"launcher: B31 registered network-name display installed\n");
 }
 fprintf(stderr,"launcher: %s hooks installed\n",abi->name);
}
#endif /* LAUNCHER_FORMAT_TEST */
