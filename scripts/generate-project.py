#!/usr/bin/env python3
"""Generate the Xcode project. Stable IDs keep diffs reviewable."""
from pathlib import Path
import hashlib
import json

def key(name): return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def q(value): return json.dumps(value)
objects = {}
def add(name, body):
    objects[key(name)] = body
    return key(name)
files = sorted(Path('Sources/PressureCore').glob('*.swift')) + sorted(Path('Sources/PressureUI').glob('*.swift')) + [Path('Sources/PressureApp/main.swift'), Path('Sources/CPressure/CPressure.c')]
refs, builds = [], []
for path in files:
    ref=add(str(path), f'isa = PBXFileReference; lastKnownFileType = {"sourcecode.c.c" if path.suffix == ".c" else "sourcecode.swift"}; path = {q(str(path))}; sourceTree = SOURCE_ROOT;')
    refs.append(ref)
    builds.append(add('build:'+str(path), f'isa = PBXBuildFile; fileRef = {ref};'))
resource_builds = []
for path in sorted(Path('Resources/Sounds').glob('*')) + sorted(Path('Resources/Achievements').glob('*.png')):
    ref = add(str(path), f'isa = PBXFileReference; lastKnownFileType = {"audio.wav" if path.suffix == ".wav" else "image.png" if path.suffix == ".png" else "text"}; path = {q(str(path))}; sourceTree = SOURCE_ROOT;')
    refs.append(ref)
    resource_builds.append(add('build:'+str(path), f'isa = PBXBuildFile; fileRef = {ref};'))
resources=add('resources',f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(resource_builds)},); runOnlyForDeploymentPostprocessing = 0;')
product=add('product','isa = PBXFileReference; explicitFileType = wrapper.application; path = Pressure.app; sourceTree = BUILT_PRODUCTS_DIR;')
products=add('products',f'isa = PBXGroup; children = ({product},); name = Products; sourceTree = "<group>";')
main=add('main',f'isa = PBXGroup; children = ({",".join(refs+[products])},); sourceTree = "<group>";')
sources=add('sources',f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(builds)},); runOnlyForDeploymentPostprocessing = 0;')
sparkle=add('sparkle-package','isa = XCRemoteSwiftPackageReference; repositoryURL = "https://github.com/sparkle-project/Sparkle"; requirement = { kind = exactVersion; version = "2.10.1"; };')
sparkle_product=add('sparkle-product',f'isa = XCSwiftPackageProductDependency; package = {sparkle}; productName = Sparkle;')
sparkle_build=add('sparkle-build',f'isa = PBXBuildFile; productRef = {sparkle_product};')
frameworks=add('frameworks',f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({sparkle_build},); runOnlyForDeploymentPostprocessing = 0;')
configIDs=[]
for name in ['Debug','Release']:
    settings={
      'PRODUCT_NAME':'Pressure',
      'PRODUCT_BUNDLE_IDENTIFIER':'local.pressure.development' if name=='Debug' else 'com.github.tomfordrumm.pressure',
      'INFOPLIST_FILE':'Sources/PressureApp/Info.plist','MACOSX_DEPLOYMENT_TARGET':'14.0',
      'SDKROOT':'macosx','ARCHS':'arm64 x86_64','ONLY_ACTIVE_ARCH':'NO','SWIFT_VERSION':'5.0',
      'SWIFT_INCLUDE_PATHS':'$(SRCROOT)/Sources/CPressure/include',
      'HEADER_SEARCH_PATHS':'$(SRCROOT)/Sources/CPressure/include',
      'CODE_SIGN_STYLE':'Manual','CODE_SIGN_IDENTITY':'-',
      'ENABLE_HARDENED_RUNTIME':'YES','ENABLE_APP_SANDBOX':'NO',
      'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if name=='Debug' else '-O',
      'GCC_OPTIMIZATION_LEVEL':'0' if name=='Debug' else 's',
      'CLANG_ENABLE_MODULES':'YES','DEBUG_INFORMATION_FORMAT':'dwarf-with-dsym',
      'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/../Frameworks',
    }
    if name == 'Debug':
        settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = '$(inherited) DEBUG'
    configIDs.append(add('config'+name,'isa = XCBuildConfiguration; name = '+name+'; buildSettings = {'+''.join(f'{k} = {q(v)};' for k,v in settings.items())+'};'))
configs=add('configs',f'isa = XCConfigurationList; buildConfigurations = ({",".join(configIDs)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
target=add('target',f'isa = PBXNativeTarget; buildConfigurationList = {configs}; buildPhases = ({sources},{frameworks},{resources},); buildRules = (); dependencies = (); name = Pressure; packageProductDependencies = ({sparkle_product},); productName = Pressure; productReference = {product}; productType = "com.apple.product-type.application";')
project=add('project',f'isa = PBXProject; buildConfigurationList = {configs}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en,ru); mainGroup = {main}; packageReferences = ({sparkle},); productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target},);')
Path('Pressure.xcodeproj/project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+''.join(f'{k} = {{ {v} }};\n' for k,v in objects.items())+f'}}; rootObject = {project}; }}\n')
Path('Pressure.xcodeproj/xcshareddata/xcschemes/Pressure.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Pressure.app" BlueprintName="Pressure" ReferencedContainer="container:Pressure.xcodeproj"/></BuildActionEntry></BuildActionEntries></BuildAction><LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Pressure.app" BlueprintName="Pressure" ReferencedContainer="container:Pressure.xcodeproj"/></BuildableProductRunnable></LaunchAction><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>''')
