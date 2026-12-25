"""Writes Cozzy/CozzyAR.xcodeproj and Cozzy/Info.plist. No dependencies."""
from pathlib import Path
import hashlib, plistlib, sys

VERSION, BUILD = "1.1.0", sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else "100"
USE_MEDIAPIPE = "--mediapipe" in sys.argv[1:]
root = Path(__file__).resolve().parents[1]
objects = []

def uid(key): return hashlib.sha256(("cozzy1" + key).encode()).hexdigest()[:24].upper()
def obj(key, kind, fields):
    objects.append(f"{uid(key)} = {{ isa = {kind}; {fields} }};")
    return uid(key)
def group(xs): return "(" + ", ".join(xs) + ")"

refs, sources, frameworks = [], [], []
for f in sorted((root / "App").iterdir()):
    kind = {".swift": "sourcecode.swift", ".metal": "sourcecode.metal"}.get(f.suffix)
    if not kind: continue
    ref = obj(f.name, "PBXFileReference", f'lastKnownFileType = {kind}; path = "App/{f.name}"; sourceTree = SOURCE_ROOT;')
    refs.append(ref)
    sources.append(obj("item" + f.name, "PBXBuildFile", f"fileRef = {ref};"))
# The app icon stays shared with the previous version.
icon = obj("icon", "PBXFileReference", 'lastKnownFileType = folder.assetcatalog; path = "../App/Assets.xcassets"; sourceTree = SOURCE_ROOT;')
refs.append(icon)
resources = [obj("itemicon", "PBXBuildFile", f"fileRef = {icon};")]
if USE_MEDIAPIPE:
    for fw in ("MediaPipeTasksCommon.framework", "MediaPipeTasksVision.framework"):
        ref = obj("fw_" + fw, "PBXFileReference", f'lastKnownFileType = wrapper.framework; name = {fw}; path = "build/vendor/frameworks/{fw}"; sourceTree = SOURCE_ROOT;')
        refs.append(ref)
        frameworks.append(obj("item_fw_" + fw, "PBXBuildFile", f"fileRef = {ref};"))
    lib = obj("lib_mp_graphs", "PBXFileReference", 'lastKnownFileType = archive.ar; name = libMediaPipeTaskGraphs_library.a; path = "build/vendor/libs/libMediaPipeTaskGraphs_library.a"; sourceTree = SOURCE_ROOT;')
    refs.append(lib)
    frameworks.append(obj("item_lib_mp_graphs", "PBXBuildFile", f"fileRef = {lib};"))
    model = obj("mp_model", "PBXFileReference", 'lastKnownFileType = file; name = hand_landmarker.task; path = "build/vendor/hand_landmarker.task"; sourceTree = SOURCE_ROOT;')
    refs.append(model)
    resources.append(obj("item_mp_model", "PBXBuildFile", f"fileRef = {model};"))
product = obj("product", "PBXFileReference", "explicitFileType = wrapper.application; path = CozzyAR.app; sourceTree = BUILT_PRODUCTS_DIR;")
products = obj("products", "PBXGroup", f'children = ({product}); name = Products; sourceTree = "<group>";')
main = obj("main", "PBXGroup", f'children = {group(refs + [products])}; sourceTree = "<group>";')
phases = [obj(k, f"PBX{k}BuildPhase", f"buildActionMask = 2147483647; files = {group(x)}; runOnlyForDeploymentPostprocessing = 0;")
          for k, x in (("Sources", sources), ("Frameworks", frameworks), ("Resources", resources))]
lists = []
for scope in ("project", "target"):
    items = []
    for mode in ("Debug", "Release"):
        o = "SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SWIFT_VERSION = 5.0; CLANG_ENABLE_MODULES = YES; MTL_FAST_MATH = NO;"
        if scope == "target":
            o += (" PRODUCT_BUNDLE_IDENTIFIER = app.cozzyar.personal; PRODUCT_NAME = CozzyAR; INFOPLIST_FILE = Info.plist;"
                  " TARGETED_DEVICE_FAMILY = 1; ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; SUPPORTS_MACCATALYST = NO; CODE_SIGN_STYLE = Automatic;")
            if USE_MEDIAPIPE:
                o += (' FRAMEWORK_SEARCH_PATHS = ("$(inherited)", "$(SRCROOT)/build/vendor/frameworks");'
                      ' LIBRARY_SEARCH_PATHS = ("$(inherited)", "$(SRCROOT)/build/vendor/libs");'
                      ' OTHER_LDFLAGS = ("-all_load", "-lc++", "-lsqlite3", "-framework", "Accelerate", "-framework", "AVFoundation",'
                      ' "-framework", "CoreMedia", "-framework", "AudioToolbox", "-framework", "CoreGraphics",'
                      ' "-framework", "CoreImage", "-framework", "CoreVideo", "-framework", "QuartzCore");')
        o += (' SWIFT_OPTIMIZATION_LEVEL = "-Onone"; DEBUG_INFORMATION_FORMAT = dwarf;' if mode == "Debug"
              else " SWIFT_COMPILATION_MODE = wholemodule; DEBUG_INFORMATION_FORMAT = dwarf;")
        items.append(obj(scope + mode, "XCBuildConfiguration", f"buildSettings = {{ {o} }}; name = {mode};"))
    lists.append(obj(scope + "list", "XCConfigurationList", f"buildConfigurations = {group(items)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;"))
target = obj("target", "PBXNativeTarget", f'buildConfigurationList = {lists[1]}; buildPhases = {group(phases)}; buildRules = (); dependencies = (); name = CozzyAR; productName = CozzyAR; productReference = {product}; productType = "com.apple.product-type.application";')
top = obj("root", "PBXProject", f'buildConfigurationList = {lists[0]}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; knownRegions = (en, Base); mainGroup = {main}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target});')
out = root / "CozzyAR.xcodeproj"
out.mkdir(exist_ok=True)
(out / "project.pbxproj").write_text("// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n" + "\n".join(objects) + f"\n}}; rootObject = {top}; }}\n")
(root / "Info.plist").write_bytes(plistlib.dumps(dict(
    CFBundleDisplayName="Cozzy AR", CFBundleName="CozzyAR", CFBundleExecutable="$(EXECUTABLE_NAME)",
    CFBundleIdentifier="$(PRODUCT_BUNDLE_IDENTIFIER)", CFBundlePackageType="APPL", CFBundleInfoDictionaryVersion="6.0",
    CFBundleShortVersionString=VERSION, CFBundleVersion=BUILD, LSRequiresIPhoneOS=True, UILaunchScreen={},
    UISupportedInterfaceOrientations=["UIInterfaceOrientationLandscapeRight"], UIRequiresFullScreen=True, UIStatusBarHidden=True,
    NSCameraUsageDescription="Shows your real room, keeps windows in place and sees your hands. Pictures are processed on this iPhone and never saved.",
    NSLocalNetworkUsageDescription="Shows the screen of your own PC when you connect it.",
    NSAppTransportSecurity=dict(NSAllowsLocalNetworking=True))))
print("Project written:", VERSION, BUILD)
