"""Regenerate the self-contained Xcode project. No external dependencies."""
from pathlib import Path
import hashlib, plistlib
root=Path(__file__).resolve().parents[1]
out=root/"CozzyAR.xcodeproj"
out.mkdir(exist_ok=True)
objects=[]
def uid(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
def obj(key,kind,fields):
    objects.append(uid(key)+" = { isa = "+kind+"; "+fields+" };")
    return uid(key)
def group(xs):return '('+', '.join(xs)+')'
refs=[]; src=[]; res=[]
for f in sorted((root/'App').iterdir()):
    typ={'.swift':'sourcecode.swift','.png':'image.png','.txt':'text','.xcassets':'folder.assetcatalog'}.get(f.suffix)
    if not typ:continue
    name=f.name
    ref=obj(name,'PBXFileReference',f'lastKnownFileType = {typ}; path = "App/{name}"; sourceTree = SOURCE_ROOT;')
    refs.append(ref)
    item=obj('item'+name,'PBXBuildFile',f'fileRef = {ref};')
    (src if f.suffix=='.swift' else res).append(item)
prod=obj('product','PBXFileReference','explicitFileType = wrapper.application; path = CozzyAR.app; sourceTree = BUILT_PRODUCTS_DIR;')
products=obj('products','PBXGroup',f'children = ({prod}); name = Products; sourceTree = "<group>";')
main=obj('main','PBXGroup','children = '+group(refs+[products])+'; sourceTree = "<group>";')
phases=[]
for kind,items in [('Sources',src),('Frameworks',[]),('Resources',res)]:
    phases.append(obj(kind,'PBX'+kind+'BuildPhase','buildActionMask = 2147483647; files = '+group(items)+'; runOnlyForDeploymentPostprocessing = 0;'))
configs=[]
for scope in ['project','target']:
    items=[]
    for mode in ['Debug','Release']:
        opts='SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SWIFT_VERSION = 5.0; CLANG_ENABLE_MODULES = YES;'
        if scope=='target':
            opts+=' PRODUCT_BUNDLE_IDENTIFIER = app.cozzyar.personal; PRODUCT_NAME = CozzyAR; INFOPLIST_FILE = App/Info.plist; TARGETED_DEVICE_FAMILY = 1; ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; SUPPORTS_MACCATALYST = NO; CODE_SIGN_STYLE = Automatic;'
        if mode=='Debug': opts+=' SWIFT_OPTIMIZATION_LEVEL = "-Onone"; DEBUG_INFORMATION_FORMAT = dwarf;'
        items.append(obj(scope+mode,'XCBuildConfiguration',f'buildSettings = {{ {opts} }}; name = {mode};'))
    configs.append(obj(scope+'config','XCConfigurationList','buildConfigurations = '+group(items)+'; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;'))
target=obj('target','PBXNativeTarget',f'buildConfigurationList = {configs[1]}; buildPhases = {group(phases)}; buildRules = (); dependencies = (); name = CozzyAR; productName = CozzyAR; productReference = {prod}; productType = "com.apple.product-type.application";')
project=obj('root','PBXProject',f'buildConfigurationList = {configs[0]}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; knownRegions = (en, Base); mainGroup = {main}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target});')
(out/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+'\n'.join(objects)+'\n}; rootObject = '+project+'; }\n')
info=dict(CFBundleDisplayName='Cozzy AR',CFBundleName='CozzyAR',CFBundleExecutable='$(EXECUTABLE_NAME)',CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)',CFBundlePackageType='APPL',CFBundleInfoDictionaryVersion='6.0',CFBundleVersion='4',CFBundleShortVersionString='0.4.0',LSRequiresIPhoneOS=True,UILaunchScreen={},UISupportedInterfaceOrientations=['UIInterfaceOrientationLandscapeRight'],UIRequiresFullScreen=True,UIStatusBarHidden=True,NSCameraUsageDescription='Use your rear camera for pinch controls, stable window placement and an optional view of your room. Frames are processed on this iPhone.',NSMotionUsageDescription='Turn your head to look around the orbital lounge.',NSLocalNetworkUsageDescription='Connect to the PC screen you choose on your local network.',NSAppTransportSecurity=dict(NSAllowsLocalNetworking=True))
(root/'App'/'Info.plist').write_bytes(plistlib.dumps(info))

