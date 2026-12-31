#include "tinydroid_ios.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static int drawn, failed, fingers, up, number, text, turned;
static TdHandle *h;
static void logline(void *c, int32_t p, const char *t, const char *s) {
    if (p >= 6 || !strcmp(t,"InputProbe")) fprintf(stderr,"%s: %.500s\n",t,s);
    if (!strcmp(t,"InputProbe")) {
        if (strstr(s,"contacts=10 peak=10")) fingers=1;
        if (strstr(s,"contacts=0 peak=10")) up=1;
    }
}
static void event(void *c, const char *t, const char *s) {
    fprintf(stderr,"%s %.160s\n",t,s);
    if (!strcmp(t,"editor")) {
        if ((atoi(s)&15)==2) number=1;
        if ((atoi(s)&15)==1) text=1;
    }
    if (!strcmp(t,"drawn")) drawn=1;
    if (!strcmp(t,"crash")) failed=1;
    if (!strcmp(t,"turned") && !strcmp(s,"1280 720")) turned=1;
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
    if(argc!=4) return 2;
    char error[512]={0}, path[512]={0};
    TdCallbacks cb={NULL,NULL,NULL,event,logline};
    h=td_create(argv[1],argv[2],720,1280,320,"ru-RU","Asia/Yakutsk",0,cb,error,sizeof error);
    if(!h){fprintf(stderr,"%s\n",error);return 3;}
    if(td_import_apk(h,argv[3],path,sizeof path) || td_open(h,path)) return 4;
    for(int i=0;!drawn && i<100;i++)step(100);
    step(400);
    tap(280); td_text(h,"123"); step(100);
    tap(380); td_text(h,"test"); step(100);
    for(int i=0;i<10;i++){td_pointer(h,i,0,100+110*(i%5),750+180*(i/5));step(30);}
    for(int i=0;i<10;i++)td_pointer(h,i,2,140+110*(i%5),800+180*(i/5));
    step(150);
    for(int i=0;i<10;i++){td_pointer(h,i,1,140+110*(i%5),800+180*(i/5));step(30);}
    step(300);
    td_turn(h); step(800);
    td_destroy(h);
    fprintf(stderr,"drawn=%d failed=%d number=%d text=%d fingers=%d up=%d turned=%d\n",drawn,failed,number,text,fingers,up,turned);
    return !(drawn && !failed && number && text && fingers && up && turned);
}
