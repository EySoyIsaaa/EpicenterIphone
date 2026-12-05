"""Build portable iOS core regressions on the host. Products stay inside the DEV tree."""
import argparse
from pathlib import Path
import hashlib,json,subprocess,time,shutil,sys
root=Path(__file__).resolve().parents[1]
out=root/'.dev-build'/'checks'
out.mkdir(parents=True,exist_ok=True)
args=argparse.ArgumentParser()
args.add_argument('--original',type=Path)
options=args.parse_args()
cxx=shutil.which('clang++') or shutil.which('g++')
if not cxx:raise SystemExit('C++17 compiler required')
def build(name,*sources,include=None):
    exe=out/(name+('.exe' if sys.platform=='win32' else ''))
    flags=['-std=c++17','-O2','-Wall','-Wextra','-Wpedantic','-Werror']
    if include:flags+=['-I',str(include)]
    flags+=['-I',str(root/'fusion/pcm')]
    subprocess.run([cxx,*flags,*map(str,sources),'-o',str(exe)],check=True,cwd=out)
    return exe
lyrics=root/'fusion/lyrics'
tests=root/'ios-native/Tests'
vendor=out/'pugixml.o'
subprocess.run([cxx,'-std=c++17','-O2','-c',str(lyrics/'vendor/pugixml/pugixml.cpp'),'-o',str(vendor)],check=True)
subprocess.run([build('lyrics',tests/'FusionLyricsChecks.cpp',lyrics/'Lyrics.cpp',lyrics/'Embedded.cpp',vendor)],check=True)
experiment=root/'fusion/pcm'
core=root/'plugins/epicenter-native-ios/ios/DSP'
probe=build('pcm-experiment',tests/'FusionPCMChecks.cpp',experiment/'PCMExperiment.cpp',
            core/'EpicenterDSPCore.cpp',include=core)
experiment_report=subprocess.check_output([probe],text=True)
(out/'pcm-experiment.json').write_text(experiment_report)
print(experiment_report)
# Build 26: complete bridge (commercial 12.0 bridge vs RealtimeEpicenter), not only the core.
bridge=build('bridge-equivalence',tests/'BridgeEquivalenceChecks.cpp',core/'EpicenterDSPCore.cpp',include=core)
bridge_run=subprocess.run([bridge],text=True,capture_output=True)
(out/'bridge-equivalence.json').write_text(bridge_run.stdout)
bridge_report=json.loads(bridge_run.stdout)
print(json.dumps({'bridgeCases':len(bridge_report['steadyState']),'bridgeFailures':bridge_report['failures'],
                  'transitionSeconds':bridge_report['transitionSeconds']}))
if bridge_run.returncode:raise SystemExit('Bridge equivalence failed; see .dev-build/checks/bridge-equivalence.json')
# Build 26: localhost PCM link reader, build 25 hard edges vs soft underrun recovery.
link=build('link-recovery',tests/'LinkRecoveryChecks.cpp')
link_run=subprocess.run([link],text=True,capture_output=True)
(out/'link-recovery.json').write_text(link_run.stdout)
print(link_run.stdout)
if link_run.returncode:raise SystemExit('Link recovery checks failed: '+link_run.stderr)
results={}
for label,project in [('dev',root),('original',options.original)]:
    if project is None:continue
    dsp=project.resolve()/'plugins/epicenter-native-ios/ios/DSP'
    core=dsp/'EpicenterDSPCore.cpp'
    exe=build(label+'-regression',tests/'DSPRegressionChecks.cpp',core,include=dsp)
    regression=subprocess.check_output([exe],text=True)
    exe=build(label+'-comparison',tests/'FusionDSPComparison.cpp',core,include=dsp)
    path=out/(label+'.f32')
    t=time.perf_counter()
    proc=subprocess.Popen([exe,str(path)])
    cpu=None;peak=None
    if sys.platform=='win32':
        import ctypes
        from ctypes import wintypes
        kernel=ctypes.WinDLL('kernel32')
        handle=wintypes.HANDLE(int(proc._handle))
        proc.wait()
        times=[ctypes.c_ulonglong() for _ in range(4)]
        if kernel.GetProcessTimes(handle,*map(ctypes.byref,times)):cpu=(times[2].value+times[3].value)/10_000_000
        class Counters(ctypes.Structure):
            _fields_=[('cb',wintypes.DWORD),('PageFaultCount',wintypes.DWORD)]+[(k,ctypes.c_size_t) for k in ('PeakWorkingSetSize','WorkingSetSize','QuotaPeakPagedPoolUsage','QuotaPagedPoolUsage','QuotaPeakNonPagedPoolUsage','QuotaNonPagedPoolUsage','PagefileUsage','PeakPagefileUsage')]
        info=Counters();info.cb=ctypes.sizeof(info)
        if ctypes.WinDLL('psapi').GetProcessMemoryInfo(handle,ctypes.byref(info),info.cb):peak=info.PeakWorkingSetSize
    if proc.wait():raise SystemExit('DSP rendering failed')
    results[label]=dict(sha256=hashlib.sha256(path.read_bytes()).hexdigest(),bytes=path.stat().st_size,wallSeconds=round(time.perf_counter()-t,3),cpuSeconds=cpu,peakWorkingSetBytes=peak,regression=regression)
if 'original' in results and results['original']['sha256']!=results['dev']['sha256']:raise SystemExit('DSP outputs differ')
(out/'measurements.json').write_text(json.dumps(results,indent=2))
print(json.dumps(results,indent=2))
