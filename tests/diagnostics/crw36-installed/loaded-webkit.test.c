#include "LoadedWebKit.h"
#include <assert.h>

struct Fixture {
    struct mach_header_64 header;
    struct uuid_command uuid;
    struct dylib_command dylib;
    char name[8];
};
int main(void) {
    struct Fixture x={0};struct CRW36MachIdentity found={0};
    x.header.magic=MH_MAGIC_64;x.header.filetype=MH_DYLIB;x.header.cputype=CPU_TYPE_ARM64;x.header.ncmds=2;
    x.header.sizeofcmds=sizeof x-sizeof x.header;
    x.uuid.cmd=LC_UUID;x.uuid.cmdsize=sizeof x.uuid;x.uuid.uuid[0]=42;
    x.dylib.cmd=LC_ID_DYLIB;x.dylib.cmdsize=sizeof x.dylib+sizeof x.name;
    x.dylib.dylib.name.offset=sizeof x.dylib;x.dylib.dylib.current_version=0x66650109;
    strcpy(x.name,"WebKit");
    assert(crw36MachIdentity(&x,sizeof x,&found)&&found.uuid[0]==42&&found.current==0x66650109);
    assert(!crw36MachIdentity(&x,sizeof x-1,&found));
    x.uuid.uuid[0]=0;assert(!crw36MachIdentity(&x,sizeof x,&found));x.uuid.uuid[0]=42;
    x.dylib.dylib.current_version=0;assert(!crw36MachIdentity(&x,sizeof x,&found));x.dylib.dylib.current_version=7;
    x.dylib.dylib.name.offset=12000;assert(!crw36MachIdentity(&x,sizeof x,&found));x.dylib.dylib.name.offset=sizeof x.dylib;
    x.header.ncmds=1;assert(!crw36MachIdentity(&x,sizeof x,&found));x.header.ncmds=2;
    x.uuid.cmdsize=3;assert(!crw36MachIdentity(&x,sizeof x,&found));
    return 0;
}
