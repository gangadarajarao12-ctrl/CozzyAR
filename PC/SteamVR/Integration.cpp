// Test build only. A local D3D11 texture stands in for the compositor.
// Never registers or starts the SteamVR service and reads no screen pixels.
#define COZZY_TEST
#include "driver.cpp"
#include <vector>
extern "C" __declspec(dllexport) int TestGameSpacing(){
    Bridge bridge;
    if(!bridge.open()) return -1;
    return int(bridge.gameIPD()*1000+0.5f);
}
extern "C" __declspec(dllexport) int TestSharedFrame(){
    Screen display;
    if(!display.pipe.open() || !display.pipe.live()) return 1;
    ID3D11Device* device=nullptr;
    ID3D11DeviceContext* context=nullptr;
    ID3D11Texture2D* frame=nullptr;
    IDXGIResource* resource=nullptr;
    if(FAILED(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,0,nullptr,0,
                               D3D11_SDK_VERSION,&device,nullptr,&context)))return 2;
    auto attempt = [&]() -> int {
        D3D11_TEXTURE2D_DESC d{};
        d.Width=2*eyeSize;d.Height=eyeSize;
        d.MipLevels=d.ArraySize=d.SampleDesc.Count=1;
        d.BindFlags=D3D11_BIND_SHADER_RESOURCE|D3D11_BIND_RENDER_TARGET;
        d.Format=DXGI_FORMAT_B8G8R8A8_UNORM;
        d.MiscFlags=D3D11_RESOURCE_MISC_SHARED;
        std::vector<uint32_t> pixels(2*eyeSize*eyeSize);
        for(size_t i=0;i<pixels.size();i++)pixels[i]=(i%(2*eyeSize))<eyeSize ? 0xffff0000:0xff0000ff;
        D3D11_SUBRESOURCE_DATA initial{pixels.data(),stride,0};
        if(FAILED(device->CreateTexture2D(&d,&initial,&frame)))return 3;
        if(FAILED(frame->QueryInterface(__uuidof(IDXGIResource),reinterpret_cast<void**>(&resource))))return 4;
        HANDLE handle=nullptr;
        if(FAILED(resource->GetSharedHandle(&handle)))return 5;
        context->Flush();
        vr::PresentInfo_t info{};
        info.backbufferTextureHandle=reinterpret_cast<uint64_t>(handle);
        const auto before=*reinterpret_cast<volatile LONG*>(display.pipe.data+64);
        display.Present(&info,sizeof(info));
        auto after=*reinterpret_cast<volatile LONG*>(display.pipe.data+64);
        if(before==after)return 6;
        return 0;
    };
    auto result=attempt();
    display.Deactivate();
    drop(resource);drop(frame);drop(context);drop(device);
    return result;
}
