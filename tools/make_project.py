#!/usr/bin/env python3
"""GHStatus.xcodeproj를 다시 만든다. Swift 파일을 더하거나 뺐을 때 저장소 루트에서 실행한다."""
import glob
import os

count = 0
out = []


def uid():
    global count
    count += 1
    return "A1B2C3D4E5F6%012X" % count


def add(key, body):
    out.append("\t\t%s = {%s};" % (key, body))
    return key


def items(keys):
    return "(" + "".join(k + ", " for k in keys) + ")"


sources = {"app": [], "widget": [], "phone": []}
refs = []
for path in sorted(glob.glob("App/*.swift") + glob.glob("Core/*.swift") + glob.glob("Phone/*.swift") + glob.glob("Shared/*.swift") + glob.glob("Widget/*.swift")):
    ref = add(uid(), 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "%s"; sourceTree = "<group>"; ' % path)
    refs.append(ref)
    top = path.split("/")[0]
    for target in {"App": ["app"], "Widget": ["widget"], "Core": ["app", "phone"], "Phone": ["phone"], "Shared": ["app", "widget", "phone"]}[top]:
        sources[target].append(add(uid(), "isa = PBXBuildFile; fileRef = %s; " % ref))
for path, kind in [("App/Info.plist", "text.plist.xml"), ("Phone/Info.plist", "text.plist.xml"), ("Widget/Info.plist", "text.plist.xml"), ("Widget/Widget.entitlements", "text.plist.entitlements")]:
    refs.append(add(uid(), 'isa = PBXFileReference; lastKnownFileType = %s; path = "%s"; sourceTree = "<group>"; ' % (kind, path)))

project, app, widget, phone = uid(), uid(), uid(), uid()
app_file = add(uid(), 'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "GH Status.app"; sourceTree = BUILT_PRODUCTS_DIR; ')
widget_file = add(uid(), 'isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = GHStatusWidget.appex; sourceTree = BUILT_PRODUCTS_DIR; ')
phone_file = add(uid(), 'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "GH Status Phone.app"; sourceTree = BUILT_PRODUCTS_DIR; ')
products = add(uid(), 'isa = PBXGroup; children = %s; name = Products; sourceTree = "<group>"; ' % items([app_file, widget_file, phone_file]))
main = add(uid(), 'isa = PBXGroup; children = %s; sourceTree = "<group>"; ' % items(refs + [products]))


def phases(target):
    return [
        add(uid(), "isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = %s; runOnlyForDeploymentPostprocessing = 0; " % items(sources[target])),
        add(uid(), "isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; "),
    ]


def config(settings):
    keys = []
    for name in ("Debug", "Release"):
        values = dict(settings)
        if name == "Debug" and "SDKROOT" in values:
            values.update(SWIFT_OPTIMIZATION_LEVEL='"-Onone"', ONLY_ACTIVE_ARCH="YES")
        body = "".join("%s = %s; " % pair for pair in values.items())
        keys.append(add(uid(), "isa = XCBuildConfiguration; buildSettings = {%s}; name = %s; " % (body, name)))
    return add(uid(), "isa = XCConfigurationList; buildConfigurations = %s; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; " % items(keys))


embed_file = add(uid(), "isa = PBXBuildFile; fileRef = %s; settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; " % widget_file)
embed = add(uid(), 'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = %s; name = "Embed Foundation Extensions"; runOnlyForDeploymentPostprocessing = 0; ' % items([embed_file]))
proxy = add(uid(), "isa = PBXContainerItemProxy; containerPortal = %s; proxyType = 1; remoteGlobalIDString = %s; remoteInfo = GHStatusWidget; " % (project, widget))
depends = add(uid(), "isa = PBXTargetDependency; target = %s; targetProxy = %s; " % (widget, proxy))

project_config = config(dict(
    SDKROOT="macosx", MACOSX_DEPLOYMENT_TARGET="14.0", SWIFT_VERSION="5.0",
    CODE_SIGN_STYLE="Manual", CODE_SIGN_IDENTITY='"-"', CLANG_ENABLE_MODULES="YES", GENERATE_INFOPLIST_FILE="NO"))
app_config = config(dict(
    PRODUCT_NAME='"GH Status"', PRODUCT_MODULE_NAME="GHStatus", PRODUCT_BUNDLE_IDENTIFIER="dev.junjak.ghstatus",
    INFOPLIST_FILE="App/Info.plist", LD_RUNPATH_SEARCH_PATHS='"@executable_path/../Frameworks"'))
widget_config = config(dict(
    PRODUCT_NAME="GHStatusWidget", PRODUCT_BUNDLE_IDENTIFIER="dev.junjak.ghstatus.widget",
    INFOPLIST_FILE="Widget/Info.plist", CODE_SIGN_ENTITLEMENTS="Widget/Widget.entitlements",
    SKIP_INSTALL="YES", APPLICATION_EXTENSION_API_ONLY="YES",
    LD_RUNPATH_SEARCH_PATHS='"@executable_path/../Frameworks @executable_path/../../../../Frameworks"'))
phone_config = config(dict(
    PRODUCT_NAME='"GH Status Phone"', PRODUCT_MODULE_NAME="GHStatusPhone", PRODUCT_BUNDLE_IDENTIFIER="dev.junjak.ghstatus.phone",
    SDKROOT="iphoneos", IPHONEOS_DEPLOYMENT_TARGET="17.0", TARGETED_DEVICE_FAMILY='"1,2"',
    CODE_SIGN_STYLE="Automatic", CODE_SIGN_IDENTITY='"Apple Development"',
    INFOPLIST_FILE="Phone/Info.plist", LD_RUNPATH_SEARCH_PATHS='"@executable_path/Frameworks"'))

target = 'isa = PBXNativeTarget; buildConfigurationList = %s; buildPhases = %s; buildRules = (); dependencies = %s; name = %s; productName = %s; productReference = %s; productType = "com.apple.product-type.%s"; '
add(app, target % (app_config, items(phases("app") + [embed]), items([depends]), "GHStatus", "GHStatus", app_file, "application"))
add(widget, target % (widget_config, items(phases("widget")), "()", "GHStatusWidget", "GHStatusWidget", widget_file, "app-extension"))
add(phone, target % (phone_config, items(phases("phone")), "()", "GHStatusPhone", "GHStatusPhone", phone_file, "application"))
add(project, 'isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 1500; }; buildConfigurationList = %s; compatibilityVersion = "Xcode 14.0"; developmentRegion = ko; hasScannedForEncodings = 0; knownRegions = (ko, Base, ); mainGroup = %s; productRefGroup = %s; projectDirPath = ""; projectRoot = ""; targets = %s; ' % (project_config, main, products, items([app, widget, phone])))

os.makedirs("GHStatus.xcodeproj", exist_ok=True)
with open("GHStatus.xcodeproj/project.pbxproj", "w") as f:
    f.write("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n")
    f.write("\n".join(out))
    f.write("\n\t};\n\trootObject = %s;\n}\n" % project)
