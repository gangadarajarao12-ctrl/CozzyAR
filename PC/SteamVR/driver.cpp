// Optional seated SteamVR HMD. No input injection, network sockets, controller
// emulation or background service. The companion owns the local session mapping.
#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <cmath>
#include <cstring>
#include <openvr_driver.h>

namespace {
constexpr int eyeSize=720;
constexpr int stride=eyeSize*2*4;
constexpr int packetBytes=128+stride*eyeSize;
struct Bridge {
    HANDLE file=nullptr;
    unsigned char* data=nullptr;
    bool open() {
        if(data) return true;
        file=OpenFileMappingW(FILE_MAP_ALL_ACCESS,FALSE,L"Local\\CozzyStereo05");
        if(!file) return false;
        data=static_cast<unsigned char*>(MapViewOfFile(file,FILE_MAP_ALL_ACCESS,0,0,packetBytes));
        if(!data){ CloseHandle(file); file=nullptr; return false; }
        return true;
    }
    float gameIPD() const {
        uint32_t mm=0;
        if(data) std::memcpy(&mm,data+40,sizeof(mm));
        return (mm>=55 && mm<=75) ? float(mm)/1000.0f : 0.063f;
    }
    bool live() {
        if(!data || std::memcmp(data,"CA05",4)) return false;
        DWORD stamp;
        std::memcpy(&stamp,data+4,4);
        return (DWORD)(GetTickCount()-stamp)<500;
    }
    void close(){
        if(data) UnmapViewOfFile(data);
        if(file) CloseHandle(file);
        data=nullptr;
        file=nullptr;
    }
    ~Bridge(){ close(); }
};

template<typename T> void drop(T*& p){if(p){p->Release();p=nullptr;}}
class Screen final: public vr::ITrackedDeviceServerDriver, public vr::IVRDisplayComponent, public vr::IVRVirtualDisplay {
    ID3D11Device* dev=nullptr;
    ID3D11DeviceContext* ctx=nullptr;
    ID3D11Texture2D* staging=nullptr;
    DXGI_FORMAT format=DXGI_FORMAT_UNKNOWN;
    LARGE_INTEGER rate{},zero{};
    double next=0;
    double timeNow(){
        LARGE_INTEGER q; QueryPerformanceCounter(&q);
        return double(q.QuadPart-zero.QuadPart)/double(rate.QuadPart);
    }
public:
    Bridge pipe;
    vr::TrackedDeviceIndex_t id=vr::k_unTrackedDeviceIndexInvalid;
    Screen(){ QueryPerformanceFrequency(&rate); QueryPerformanceCounter(&zero); }
    vr::EVRInitError Activate(uint32_t index) override {
        if(!pipe.open()) return vr::VRInitError_Driver_HmdUnknown;
        id=index;
        auto p=vr::VRProperties();
        auto h=p->TrackedDeviceToPropertyContainer(id);
        p->SetStringProperty(h,vr::Prop_ModelNumber_String,"Cozzy AR 0.6");
        p->SetStringProperty(h,vr::Prop_ManufacturerName_String,"Cozzy");
        p->SetStringProperty(h,vr::Prop_SerialNumber_String,"cozzy-iphone-05");
        p->SetFloatProperty(h,vr::Prop_UserIpdMeters_Float,pipe.gameIPD());
        p->SetFloatProperty(h,vr::Prop_DisplayFrequency_Float,60.f);
        p->SetFloatProperty(h,vr::Prop_SecondsFromVsyncToPhotons_Float,0.026f);
        p->SetUint64Property(h,vr::Prop_CurrentUniverseId_Uint64,55005);
        p->SetBoolProperty(h,vr::Prop_IsOnDesktop_Bool,false);
        p->SetBoolProperty(h,vr::Prop_HasDisplayComponent_Bool,true);
        p->SetBoolProperty(h,vr::Prop_HasVirtualDisplayComponent_Bool,true);
        p->SetBoolProperty(h,vr::Prop_ReportsTimeSinceVSync_Bool,true);
        return vr::VRInitError_None;
    }
    void Deactivate() override {
        id=vr::k_unTrackedDeviceIndexInvalid;
        drop(staging); drop(ctx); drop(dev);
    }
    void EnterStandby() override {}
    void* GetComponent(const char* name) override {
        if(!_stricmp(name,vr::IVRDisplayComponent_Version))return static_cast<vr::IVRDisplayComponent*>(this);
        if(!_stricmp(name,vr::IVRVirtualDisplay_Version))return static_cast<vr::IVRVirtualDisplay*>(this);
        return nullptr;
    }
    void DebugRequest(const char*,char* response,uint32_t n) override {if(response && n) *response=0;}
    vr::DriverPose_t GetPose() override {
        vr::DriverPose_t p{};
        p.qWorldFromDriverRotation.w=p.qDriverFromHeadRotation.w=p.qRotation.w=1;
        p.result=vr::TrackingResult_Running_OutOfRange;
        if(!pipe.live())return p;
        float v[7];
        auto seq=reinterpret_cast<volatile LONG*>(pipe.data+8);
        LONG start=InterlockedCompareExchange(seq,0,0);
        if(start&1) return p;
        std::memcpy(v,pipe.data+12,sizeof(v));
        if(InterlockedCompareExchange(seq,0,0)!=start)return p;
        for(auto value:v) if(!std::isfinite(value) || std::fabs(value)>3)return p;
        float norm=v[0]*v[0]+v[1]*v[1]+v[2]*v[2]+v[3]*v[3];
        if(norm<0.99f || norm>1.01f)return p;
        p.qRotation={v[0],v[1],v[2],v[3]};
        for(int i=0;i<3;i++)p.vecPosition[i]=v[i+4];
        p.vecPosition[1]+=1.24;
        p.deviceIsConnected=p.poseIsValid=true;
        p.result=vr::TrackingResult_Running_OK;
        return p;
    }
    void GetWindowBounds(int32_t* x,int32_t* y,uint32_t* w,uint32_t* h) override {*x=*y=0;*w=eyeSize*2;*h=eyeSize;}
    bool IsDisplayOnDesktop() override {return false;}
    bool IsDisplayRealDisplay() override {return false;}
    void GetRecommendedRenderTargetSize(uint32_t* w,uint32_t* h) override {*w=*h=eyeSize;}
    void GetEyeOutputViewport(vr::EVREye e,uint32_t* x,uint32_t* y,uint32_t* w,uint32_t* h) override {
        *x=e==vr::Eye_Left ? 0:eyeSize;*y=0;*w=*h=eyeSize;
    }
    void GetProjectionRaw(vr::EVREye,float* l,float* r,float* t,float* b) override {*l=*t=-1; *r=*b=1;}
    vr::DistortionCoordinates_t ComputeDistortion(vr::EVREye,float u,float v) override {return {{u,v},{u,v},{u,v}};}
    bool ComputeInverseDistortion(vr::HmdVector2_t* p,vr::EVREye,uint32_t,float u,float v) override {p->v[0]=u;p->v[1]=v;return true;}
    void Present(const vr::PresentInfo_t* info,uint32_t bytes) override {
        if(!info || bytes<sizeof(*info) || !pipe.open() || !pipe.live())return;
        if(!dev && FAILED(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,0,nullptr,0,
                                              D3D11_SDK_VERSION,&dev,nullptr,&ctx)))return;
        ID3D11Texture2D* source=nullptr;
        auto handle=reinterpret_cast<HANDLE>(info->backbufferTextureHandle);
        if(FAILED(dev->OpenSharedResource(handle,__uuidof(ID3D11Texture2D),reinterpret_cast<void**>(&source))))return;
        D3D11_TEXTURE2D_DESC d; source->GetDesc(&d);
        bool blue=d.Format==DXGI_FORMAT_B8G8R8A8_UNORM || d.Format==DXGI_FORMAT_B8G8R8A8_UNORM_SRGB || d.Format==DXGI_FORMAT_B8G8R8A8_TYPELESS;
        bool red=d.Format==DXGI_FORMAT_R8G8B8A8_UNORM || d.Format==DXGI_FORMAT_R8G8B8A8_UNORM_SRGB || d.Format==DXGI_FORMAT_R8G8B8A8_TYPELESS;
        if((!blue && !red) || d.Width!=eyeSize*2 || d.Height!=eyeSize || d.SampleDesc.Count!=1 || d.ArraySize!=1){drop(source);return;}
        if(!staging || d.Format!=format) {
            drop(staging);
            format=d.Format;
            d.Usage=D3D11_USAGE_STAGING;
            d.BindFlags=d.MiscFlags=0;
            d.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
            if(FAILED(dev->CreateTexture2D(&d,nullptr,&staging))){drop(source);return;}
        }
        ctx->CopyResource(staging,source);
        drop(source);
        D3D11_MAPPED_SUBRESOURCE mapped{};
        if(FAILED(ctx->Map(staging,0,D3D11_MAP_READ,0,&mapped)))return;
        auto stamp=reinterpret_cast<volatile LONG*>(pipe.data+64);
        InterlockedIncrement(stamp);
        pipe.data[68]=blue?1:0;
        for(int i=0;i<eyeSize;i++)std::memcpy(pipe.data+128+i*stride,
            static_cast<unsigned char*>(mapped.pData)+i*mapped.RowPitch,stride);
        InterlockedIncrement(stamp);
        ctx->Unmap(staging,0);
    }
    void WaitForPresent() override {
        const double t=timeNow();
        if(next<t)next=t;
        next+=1./60;
        auto delay=(next-timeNow())*1000;
        if(delay>0 && delay<25) Sleep(DWORD(delay));
    }
    bool GetTimeSinceLastVsync(float* secs,uint64_t* counter) override {
        double t=timeNow(); *counter=uint64_t(t*60.); *secs=float(t-double(*counter)/60.); return true;
    }
};
class Provider final:public vr::IServerTrackedDeviceProvider {
public:
    Screen hmd;
    vr::EVRInitError Init(vr::IVRDriverContext* context) override {
        VR_INIT_SERVER_DRIVER_CONTEXT(context)
        if(!hmd.pipe.open() || !hmd.pipe.live())return vr::VRInitError_Driver_HmdUnknown;
        return vr::VRServerDriverHost()->TrackedDeviceAdded("cozzy-iphone-05",vr::TrackedDeviceClass_HMD,&hmd) ?
            vr::VRInitError_None:vr::VRInitError_Driver_Failed;
    }
    void Cleanup() override {hmd.Deactivate();hmd.pipe.close();VR_CLEANUP_SERVER_DRIVER_CONTEXT()}
    const char* const* GetInterfaceVersions() override {return vr::k_InterfaceVersions;}
    void RunFrame() override {
        if(hmd.id!=vr::k_unTrackedDeviceIndexInvalid)
            vr::VRServerDriverHost()->TrackedDevicePoseUpdated(hmd.id,hmd.GetPose(),sizeof(vr::DriverPose_t));
    }
    bool ShouldBlockStandbyMode() override {return false;}
    void EnterStandby() override {}
    void LeaveStandby() override {}
};
Provider driver;
}
extern "C" __declspec(dllexport) void* HmdDriverFactory(const char* name,int* code){
    if(name && !std::strcmp(name,vr::IServerTrackedDeviceProvider_Version))return &driver;
    if(code)*code=vr::VRInitError_Init_InterfaceNotFound;
    return nullptr;
}
#ifdef COZZY_TEST
extern "C" __declspec(dllexport) int CheckBridge(){
    Screen h;
    if(!h.pipe.open())return -1;
    auto pose=h.GetPose();
    uint32_t x,y,w,t;
    h.GetEyeOutputViewport(vr::Eye_Right,&x,&y,&w,&t);
    return pose.poseIsValid && std::fabs(pose.qRotation.w-1)<0.001 && x==720 && w==720 && t==720;
}
#endif
