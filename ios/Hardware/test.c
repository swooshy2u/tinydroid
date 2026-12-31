#include "tinydroid_ios.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static int drawn, failed, scan, photo, cancel, gatt, commands;
static TdHandle *h;
static void logline(void *c, int32_t p, const char *t, const char *s) {
    if (p >= 6 || !strcmp(t,"DeviceProbe")) fprintf(stderr,"%s: %.500s\n",t,s);
    if (!strcmp(t,"DeviceProbe")) {
        if (!strcmp(s,"SCAN_OK")) scan=1;
        if (!strcmp(s,"PHOTO_OK")) photo=1;
        if (!strcmp(s,"CANCEL_OK")) cancel=1;
        if (!strcmp(s,"GATT_OK")) gatt=1;
    }
}
#define A "02:11:22:33:44:55"
#define S "0000aaaa-0000-1000-8000-00805f9b34fb"
#define C "0000abcd-0000-1000-8000-00805f9b34fb"
#define P A " " S " " C
static void event(void *c, const char *t, const char *s) {
    fprintf(stderr,"%s %.160s\n",t,s);
    const char *ops[]={"scan","connect " A,"discover " A,"read " P,"write " P " Ag==","notify " P " 1","subscribe " P " 1","disconnect " A};
    if (!strncmp(s,"ios-device ",11) && commands<8 && !strcmp(s+11,ops[commands])) commands++;
    if (!strcmp(t,"drawn")) drawn=1;
    if (!strcmp(t,"crash")) failed=1;
}
static long ms(void){
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    return t.tv_sec*1000 + t.tv_nsec/1000000;
}
static void step(int delay) {
    long end=ms()+delay;
    while (!failed && ms()<end) {
        double wait=td_step(h,8);
        if(wait<0){ failed=1; break; }
        if(wait>1) usleep((wait>10 ? 10:wait)*1000);
    }
}
static void tap(float y){
    td_pointer(h,0,0,180,y); step(60); td_pointer(h,0,1,180,y); step(400);
}
int main(int argc,char**argv){
    if(argc!=5 && argc!=6) return 2;
    char error[512]={0}, path[512]={0};
    TdCallbacks cb={NULL,NULL,NULL,event,logline};
    h=td_create(argv[1],argv[2],720,1280,320,"ru-RU","Asia/Yakutsk",0,cb,error,sizeof error);
    if(!h){fprintf(stderr,"%s\n",error);return 3;}
    if(td_import_apk(h,argv[3],path,sizeof path) || td_open(h,path)) return 4;
    for(int i=0;!drawn && i<100;i++)step(100);
    step(400);
    td_device(h,"on",NULL,0);
    step(150);
    tap(380);
    td_device(h,"adv 02:11:22:33:44:55 -55 AgEGBQlUZXN0",NULL,0);
    step(300);
    if(argc==6) {
        const char *msgs[]={"state " A " 2 0","service " A " " S,"char " P " 26","done " A " 0","read " P " 0 AQ==","written " P " 0","sub " P " 0","value " P " 0 Aw=="};
        for(int i=0;i<8;i++){td_device(h,msgs[i],NULL,0);step(130);}
    }
    tap(236);
    FILE *f=fopen(argv[4],"rb"); if(!f)return 9;
    unsigned char data[64000];
    size_t n=fread(data,1,sizeof data,f);fclose(f);
    td_device(h,"photo",data,n);
    step(600);
    tap(236);td_device(h,"photo",NULL,0);step(400);
    td_destroy(h);
    return failed || !scan || !photo || !cancel || (argc==6 && (!gatt || commands!=8));
}
