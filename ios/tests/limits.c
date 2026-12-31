// Emulate Darwin's fixed placement constraints on the test process.
#include <sys/mman.h>
#include <stdint.h>
#include <errno.h>
#include <stdio.h>
extern void *__real_mmap(void*,size_t,int,int,int,off_t);
void *__wrap_mmap(void *a,size_t n,int p,int f,int fd,off_t o){
  if (((f&MAP_FIXED)&&((uintptr_t)a%16384))||(fd>=0&&o%16384)) {
     errno=EINVAL; return MAP_FAILED;
  }
  if(!(f&MAP_FIXED) && !a && fd<0 && (f&MAP_ANONYMOUS) && !p && n) {
   size_t span=(n+4095)&~4095ul;
   void *m=__real_mmap(0,span+16384,p,f,fd,o);
   if(m==MAP_FAILED)return m;
   size_t d=(-(uintptr_t)m)&16383;
   if(d)munmap(m,d);
   munmap((char*)m+d+span,16384-d);
   return (char*)m+d;
  }
  return __real_mmap(a,n,p,f,fd,o);
}
