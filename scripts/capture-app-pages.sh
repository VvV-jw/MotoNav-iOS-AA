#!/usr/bin/env bash
# Native screenshots of production SwiftUI Views, using explicit simulator-only
# service adapters. No real key, device, GPS, navigation SDK or BLE is accessed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/output/ios/app-pages"
BUILD="$ROOT/.build/app-pages-preview"
DERIVED="$BUILD/DerivedData"
TEST_FILTER="${MOTONAV_UI_TEST_FILTER:-}"
if [[ -n "$TEST_FILTER" && ! "$TEST_FILTER" =~ ^AppPagesUITests/test[A-Za-z0-9_]+$ ]]; then
  printf 'Invalid native UI diagnostic test filter.\n' >&2
  exit 2
fi
mkdir -p "$OUT" "$ROOT/output/ios/logs"
python3 "$ROOT/ios/previews/create-app-pages-project.py"
PROJECT="$BUILD/MotoNavPages.xcodeproj"
RUNTIME="$(xcrun simctl list runtimes --json | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x.get("isAvailable") and x["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")]; assert r; print(sorted(r,key=lambda x:tuple(int(v) for v in x["version"].split(".")))[-1]["identifier"])')"
TYPE="$(xcrun simctl list devicetypes --json | python3 -c 'import json,sys; ds=[x for x in json.load(sys.stdin)["devicetypes"] if x["name"]=="iPhone 16 Pro Max"]; assert ds; print(ds[0]["identifier"])')"
DEVICE="$(xcrun simctl create MotoNav-AA10-App-Pages "$TYPE" "$RUNTIME")"
cleanup() { xcrun simctl shutdown "$DEVICE" >/dev/null 2>&1 || true; xcrun simctl delete "$DEVICE" >/dev/null 2>&1 || true; }
trap cleanup EXIT
xcrun simctl boot "$DEVICE"
python3 - "$DEVICE" <<'PY'
import subprocess, sys
subprocess.run(['xcrun','simctl','bootstatus',sys.argv[1],'-b'],check=True,timeout=600)
PY
xcrun simctl status_bar "$DEVICE" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100
python3 - "$PROJECT" "$DEVICE" "$DERIVED" <<'PY'
import subprocess, sys
subprocess.run(['xcodebuild','-quiet','-project',sys.argv[1],'-scheme','MotoNavPages','-destination','id='+sys.argv[2],'-derivedDataPath',sys.argv[3],'build-for-testing'],check=True,timeout=900)
PY
APP="$DERIVED/Build/Products/Debug-iphonesimulator/MotoNavPages.app"
xcrun simctl install "$DEVICE" "$APP"
xcrun swiftc -O "$ROOT/ios/previews/AppPagesFrameAudit.swift" -o "$BUILD/frame-audit"
SCENES=(
  page-home-top page-home-bottom
  page-display-top page-display-bottom
  page-voice page-voice-call page-voice-call-large-font
  page-settings-top page-settings-middle page-settings-bottom page-keys
  page-key-setup-top page-key-setup-bottom
  page-maintenance-saved page-maintenance-saving page-maintenance-failed
  page-maintenance-too-large page-maintenance-mismatch
  page-diagnostics-empty page-diagnostics-sample
  page-planner-motorcycle page-planner-bicycle page-planner-drive-top page-planner-drive-bottom
  page-navigation-independent page-navigation-drive-controls
  page-history page-place-picker page-motor-login
  page-home-large-font page-display-large-font
  page-home-search-flow page-navigation-independent-night page-navigation-independent-gta-night
  page-search-home page-search-results page-home-place
  page-journeys-empty page-journeys-populated page-journeys-large-font
  page-vias-editor page-vias-editor-large-font
  page-home-active-muted page-home-active-speaking
  page-home-cruising page-home-cruising-large-font
  page-navigation-drive-muted page-navigation-independent-muted
  page-navigation-drive-muted-large-font page-navigation-independent-muted-large-font
  page-device-connected page-device-disconnected page-device-long-name-large-font
  page-device-sheet-ready page-device-sheet-searching page-device-sheet-disconnected
  page-style-floating page-style-coast page-style-gta6
)
# Every normal production page is captured in both visual modes. The two
# navigation night scenes already in the list retain their established names.
for scene in "${SCENES[@]}"; do
  if [[ "$scene" != *night* ]]; then SCENES+=("${scene}-night"); fi
done
if [[ -z "$TEST_FILTER" ]]; then
python3 - "$DEVICE" "$OUT" "$BUILD" "${SCENES[@]}" <<'PY'
from pathlib import Path
import hashlib, json, shutil, subprocess, sys, time
device, out, build = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
container = Path(subprocess.check_output(['xcrun','simctl','get_app_container',device,'local.motonav.app-pages-preview','data'],text=True).strip())
marker = container/'Documents'/'preview-frame-ready.json'
records = []
for scene in dict.fromkeys(sys.argv[4:]):
    attempts, accepted, launches = 0, None, []
    candidate = build/'frame-candidate.png'
    for launch in range(1, 3):
        # A simulator can stop presenting after many process launches. Retry once
        # with fresh readiness and image files; never accept an empty frame.
        subprocess.run(['xcrun','simctl','terminate',device,'local.motonav.app-pages-preview'],check=False,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        marker.unlink(missing_ok=True)
        candidate.unlink(missing_ok=True)
        launched = subprocess.run(['xcrun','simctl','launch','--terminate-running-process',device,'local.motonav.app-pages-preview',scene],check=True,capture_output=True,text=True)
        process_id = int(launched.stdout.strip().rsplit(':',1)[1])
        deadline, previous, launch_attempts, audit = time.monotonic()+45, None, 0, None
        while time.monotonic() < deadline:
            time.sleep(0.4)
            try: ready = json.loads(marker.read_text())
            except (OSError,json.JSONDecodeError): continue
            if ready.get('scene') != scene or ready.get('processID') != process_id or ready.get('displayFrames',0)<3: continue
            subprocess.run(['xcrun','simctl','io',device,'screenshot',str(candidate)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            audit=json.loads(subprocess.check_output([str(build/'frame-audit'),str(candidate)],text=True))
            (out/(scene+'-last-frame-audit.json')).write_text(json.dumps(audit,indent=2)+'\n')
            attempts+=1
            launch_attempts+=1
            digest=hashlib.sha256(candidate.read_bytes()).hexdigest()
            if audit['meaningfulBody'] and digest==previous:
                shutil.copyfile(candidate,out/(scene+'.png'))
                accepted={'scene':scene,'attempts':attempts,'launchAttempts':launch,'recoveredByColdLaunch':launch>1,'readyMarker':ready,'frameAudit':audit,'stableConsecutiveFrames':2,'sha256':digest}
                break
            previous = digest if audit['meaningfulBody'] else None
        launches.append({'launch':launch,'processID':process_id,'attempts':launch_attempts,'accepted':accepted is not None,'lastFrameAudit':audit})
        if accepted is not None:
            accepted['launches'] = launches
            records.append(accepted)
            print('Captured stable nonempty native page:',scene,flush=True)
            break
        if candidate.exists():
            shutil.copyfile(candidate,out/(f'debug-{scene}-launch-{launch}.png'))
            shutil.copyfile(candidate,out/('debug-'+scene+'.png'))
        (out/(scene+'-launch-attempts.json')).write_text(json.dumps(launches,indent=2)+'\n')
        if launch == 1:
            print('Retrying native scene with a fresh cold launch:',scene,flush=True)
    if accepted is None:
        raise AssertionError(f'No stable, nonempty native frame for {scene}; attempts={attempts}; launches={launches}')
(out/'capture-readiness.json').write_text(json.dumps({'method':'Active-scene display-frame marker + CoreGraphics nonempty-body audit + two identical consecutive captures','scenes':records},ensure_ascii=False,indent=2)+'\n')
PY
fi
python3 - "$PROJECT" "$DEVICE" "$DERIVED" "$OUT" "$TEST_FILTER" <<'PY'
from pathlib import Path
import json, subprocess, sys
result=Path(sys.argv[4])/'AppPagesUITests.xcresult'
test_filter=sys.argv[5]
arguments=['xcodebuild','-project',sys.argv[1],'-scheme','MotoNavPages','-destination','id='+sys.argv[2],'-derivedDataPath',sys.argv[3],'-parallel-testing-enabled','NO','-resultBundlePath',str(result)]
if test_filter: arguments+=['-only-testing:MotoNavPagesUITests/'+test_filter]
test_timeout=900 if test_filter else 1800
test_process=subprocess.run(arguments+['test-without-building'],check=False,timeout=test_timeout)
# Verify the installed Xcode's command syntax before using it. Xcode 16 emits
# JSON by default; only pass --format when its own help advertises that option.
command=['xcrun','xcresulttool','get','test-results','summary']
help_result=subprocess.run(command+['--help'],check=True,capture_output=True,text=True)
(Path(sys.argv[4])/'xcresult-summary-help.txt').write_text(help_result.stdout+help_result.stderr)
arguments=command+['--path',str(result)]
if '--format' in help_result.stdout+help_result.stderr: arguments+=['--format','json']
actual=subprocess.run(arguments,check=True,capture_output=True,text=True)
summary=json.loads(actual.stdout)
(Path(sys.argv[4])/'ui-tests-summary.json').write_text(json.dumps(summary,indent=2)+'\n')
if test_process.returncode:
    print('UI test result summary:',json.dumps(summary,ensure_ascii=False)[:12000],flush=True)
assert test_process.returncode==0, 'UI tests failed; details saved in ui-tests-summary.json'
expected=1 if test_filter else 25
if test_filter:
    assert summary['totalTestCount']==1, summary
else:
    assert summary['totalTestCount']==25, summary
assert summary['failedTests']==0, summary
assert summary['skippedTests']==0, summary
assert summary['passedTests']==expected, summary
print(f'PASS xcresult verified: {expected} passed, 0 failed, 0 skipped.')
PY
if [[ -n "$TEST_FILTER" ]]; then
  printf 'Diagnostic test completed; full-page validation was not requested.\n'
  exit 0
fi
python3 - "$OUT" "$RUNTIME" "$ROOT" <<'PY'
from pathlib import Path
import hashlib, json, struct, sys
root=Path(sys.argv[1]); file=root/'manifest.json'; report=json.loads(file.read_text())
repo=Path(sys.argv[3])
scenes=[]
for image in sorted(root.glob('page-*.png')):
    data=image.read_bytes(); assert data[:8]==b'\x89PNG\r\n\x1a\n'
    width,height=struct.unpack('>II',data[16:24])
    assert width>=1000 and height>width
    scenes.append({'scene':image.stem,'file':image.name,'width':width,'height':height,'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest(),'syntheticInputs':True,'sdkPlaceholder':any(x in image.stem for x in ['planner-','navigation-'])})
assert len(scenes)==115, len(scenes)
summary=json.loads((root/'ui-tests-summary.json').read_text())
assert summary['totalTestCount']==summary['passedTests']==25 and summary['failedTests']==summary['skippedTests']==0
report.update({'runtime':sys.argv[2],'device':'iPhone 16 Pro Max','scenes':scenes,'uiInteractionTests':{'suite':'AppPagesUITests','tests':summary['totalTestCount'],'passed':summary['passedTests'],'failed':summary['failedTests'],'skipped':summary['skippedTests'],'result':'AppPagesUITests.xcresult','summary':'ui-tests-summary.json','scope':'Production SwiftUI controls with explicit test service adapters'}})
readiness=json.loads((root/'capture-readiness.json').read_text())
assert len(readiness['scenes'])==115 and all(x['frameAudit']['meaningfulBody'] and x['stableConsecutiveFrames']==2 for x in readiness['scenes'])
report['captureReadiness']='capture-readiness.json'
report['previewSourceHashes']={name:hashlib.sha256((repo/name).read_bytes()).hexdigest() for name in [
    'ios/previews/AppPagesAdapters.swift', 'ios/previews/AppPagesPreview.swift',
    'ios/previews/AppPagesUITests.swift', 'ios/previews/create-app-pages-project.py',
    'scripts/capture-app-pages.sh']}
file.write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print('PASS native iOS page screenshots:',len(scenes),'scenes; 25 UI interaction tests.')
PY
