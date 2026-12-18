// Only loaded by the disposable native test driver. No image-list enumeration.
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <mach-o/loader.h>
#import <ptrauth.h>
#include <stdbool.h>
#include <string.h>

struct CRW36MachIdentity { unsigned char uuid[16]; uint32_t current; char installName[192]; };
static bool crw36MachIdentity(const void *input,size_t readable,struct CRW36MachIdentity *result) {
    if(!input||!result||readable<sizeof(struct mach_header_64))return false;
    struct mach_header_64 h;memcpy(&h,input,sizeof h);
    if(h.magic!=MH_MAGIC_64||h.filetype!=MH_DYLIB||h.cputype!=CPU_TYPE_ARM64||h.ncmds==0||h.ncmds>512||
       h.sizeofcmds>131072||h.sizeofcmds>readable-sizeof h)return false;
    const unsigned char *data=(const unsigned char *)input+sizeof h;
    size_t offset=0; bool haveUUID=false,haveID=false;
    struct CRW36MachIdentity found={0};
    for(uint32_t i=0;i<h.ncmds;i++){
        if(h.sizeofcmds-offset<sizeof(struct load_command))return false;
        struct load_command lc;memcpy(&lc,data+offset,sizeof lc);
        if(lc.cmdsize<sizeof lc||lc.cmdsize>h.sizeofcmds-offset||lc.cmdsize%8)return false;
        if(lc.cmd==LC_UUID){
            if(haveUUID||lc.cmdsize!=sizeof(struct uuid_command))return false;
            struct uuid_command u;memcpy(&u,data+offset,sizeof u);
            memcpy(found.uuid,u.uuid,sizeof found.uuid);
            haveUUID=true;
        } else if(lc.cmd==LC_ID_DYLIB){
            if(haveID||lc.cmdsize<sizeof(struct dylib_command))return false;
            struct dylib_command id;memcpy(&id,data+offset,sizeof id);
            uint32_t name=id.dylib.name.offset;
            if(name<sizeof id||name>=lc.cmdsize)return false;
            const unsigned char *begin=data+offset+name,*end=memchr(begin,0,lc.cmdsize-name);
            if(!end||end==begin||(size_t)(end-begin)>=sizeof found.installName)return false;
            memcpy(found.installName,begin,(size_t)(end-begin));
            found.current=id.dylib.current_version;haveID=true;
        }
        offset+=lc.cmdsize;
    }
    bool nonzero=false;
    for(size_t i=0;i<sizeof found.uuid;i++)nonzero=nonzero||found.uuid[i]!=0;
    if(offset!=h.sizeofcmds||!haveUUID||!haveID||!nonzero||!found.current)return false;
    *result=found;
    return true;
}

#ifdef __OBJC__
static size_t crw36ReadSpan(const void *base) {
    mach_vm_address_t address=(mach_vm_address_t)(uintptr_t)base, begin=address;
    mach_vm_size_t size=0;
    vm_region_basic_info_data_64_t region={0};
    mach_msg_type_number_t count=VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object=MACH_PORT_NULL;
    kern_return_t status=mach_vm_region(mach_task_self(),&begin,&size,VM_REGION_BASIC_INFO_64,
        (vm_region_info_t)&region,&count,&object);
    if(MACH_PORT_VALID(object))mach_port_deallocate(mach_task_self(),object);
    if(status!=KERN_SUCCESS||!(region.protection&VM_PROT_READ)||begin>address||address-begin>=size)return 0;
    return (size_t)(size-(address-begin));
}
static const void *crw36Implementation(SEL sel) {
    IMP fn=class_getMethodImplementation(WKWebView.class,sel);
#if __has_feature(ptrauth_calls)
    fn=ptrauth_strip(fn,ptrauth_key_function_pointer);
#endif
    return (const void *)fn;
}
static NSDictionary *crw36LoadedWebKit(void) {
    Dl_info first={0},second={0};
    if(!dladdr(crw36Implementation(@selector(loadRequest:)),&first)||
       !dladdr(crw36Implementation(@selector(takeSnapshotWithConfiguration:completionHandler:)),&second)||
       !first.dli_fbase||first.dli_fbase!=second.dli_fbase||!first.dli_fname||!second.dli_fname||
       strcmp(first.dli_fname,second.dli_fname))return nil;
    NSString *path=[NSString stringWithUTF8String:first.dli_fname];
    NSString *const expected=@"/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit";
    if(![path isEqual:expected])return nil;
    NSBundle *bundle=[NSBundle bundleForClass:WKWebView.class];
    NSString *const logical=@"/System/Library/Frameworks/WebKit.framework/WebKit";
    NSString *declared=bundle.executableURL.URLByResolvingSymlinksInPath.path;
    // System cache can present the unversioned bundle executable alias.
    // Both actual IMPs and in-memory LC_ID_DYLIB still have to name the
    // identical versioned system image; this is not a fallback to disk.
    if(![bundle.bundleIdentifier isEqual:@"com.apple.WebKit"]||
       !([declared isEqual:expected]||[declared isEqual:logical]))return nil;
    id version=[bundle objectForInfoDictionaryKey:@"CFBundleVersion"];
    if(![version isKindOfClass:NSString.class]||
       [version rangeOfString:@"^[0-9]{1,6}(\\.[0-9]{1,6}){1,7}$" options:NSRegularExpressionSearch].location==NSNotFound)return nil;
    struct CRW36MachIdentity loaded={0};
    if(!crw36MachIdentity(first.dli_fbase,crw36ReadSpan(first.dli_fbase),&loaded)||
       strcmp(loaded.installName,expected.UTF8String))return nil;
    NSString *uuid=[[[NSUUID alloc] initWithUUIDBytes:loaded.uuid] UUIDString].lowercaseString;
    NSString *number=[NSString stringWithFormat:@"%u.%u.%u",loaded.current>>16,(loaded.current>>8)&255,loaded.current&255];
    return @{@"binding":@"two-current-method-IMPs-single-loaded-image",@"imagePath":expected,
             @"bundleVersion":version,@"machoCurrentVersion":number,@"uuid":uuid};
}
#endif
