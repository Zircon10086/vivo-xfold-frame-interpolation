"""Read-only ADB samples. No su, settings changes, restarts, taps or persistent device files."""
import argparse
import json
import re
import shutil
import subprocess
import time
from pathlib import Path

DEFAULT_PACKAGE = 'co.impactstd.K4'


def request_status(value, pids):
    """Protocol match, not proof of panel output. Accept a single tuple or the OEM envelope."""
    if not value or value == 'null':
        return 'unknown'
    if value.startswith('{'):
        try:
            obj = json.loads(value)
            opened, pid = str(obj['open']), str(obj['pid'])
            if opened == '1' and not (isinstance(obj.get('frames'),list) and obj['frames']):
                return 'unknown'
        except (ValueError, KeyError, TypeError):
            return 'unknown'
    else:
        if not re.fullmatch(r'[01]:-?\d+:\d+:\d+:\d+',value):
            return 'unknown'
        opened, _, pid, _, _ = value.split(':')
    if opened == '0':
        return 'off'
    if opened != '1' or not pid.isdecimal() or int(pid) <= 0:
        return 'unknown'
    return 'match' if pid in pids else 'other'


def parse_sample(lines):
    values = dict(line.split('=',1) for line in lines if re.match(
        '^(target|after|front|request|end_request|effective|watch|memc|sr|aux)=',line))
    pids = values.get('target','').split()
    request = values.get('request','?')
    stable = (bool(pids) and pids == values.get('after','').split()
              and request == values.get('end_request'))
    status = request_status(request,pids)
    if status == 'match' and (not stable or values.get('front') != 'yes'):
        status = 'unconfirmed'
    gw = values.get('watch','')
    seen = set(re.findall(r'settings/system/gamecube_frame_interpolation:\s+pid=(\d+)\b','\n'.join(lines)))
    listener = 'unknown' if not seen or not gw.isdecimal() else ('yes' if gw in seen else 'no')
    return (','.join(pids) or '-',values.get('front','?'),request,status,values.get('memc','?'),
            values.get('sr','?'),values.get('aux','?'),values.get('effective','?'),gw or '-',listener)


def main():
    parser = argparse.ArgumentParser(description='前台实测：检查插帧请求是否属于目标进程及 GameWatch 是否监听。')
    parser.add_argument('package', nargs='?', default=DEFAULT_PACKAGE)
    parser.add_argument('--serial')
    parser.add_argument('--seconds', type=int, default=45)
    parser.add_argument('--adb', default=shutil.which('adb') or str(Path.home() / 'Desktop/Tools/platform-tools/adb.exe'))
    args = parser.parse_args()
    if not re.fullmatch(r'[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)+', args.package) or not 1 <= args.seconds <= 300:
        parser.error('需要应用包名和 1–300 秒采样时间')
    adb = [args.adb] + (['-s', args.serial] if args.serial else []) + ['shell', '-T']

    def read(command):
        return subprocess.check_output(adb + [command], timeout=9).decode('utf8', 'replace').strip()

    if read('getprop ro.vivo.product.model') not in ('PD2266', 'PD2337') or read('am get-current-user')!='0':
        raise SystemExit('设备或当前用户不匹配')
    print('target:', args.package, 'time | PID | foreground | FI request | target FI | global MEMC | global SR | SR-linked FI | legacy | GW PID | GW observer')
    start = time.monotonic()
    while time.monotonic() - start < args.seconds:
        lines = read(f'''echo "target=$(pidof {args.package})"
echo "request=$(settings get system gamecube_frame_interpolation)"
dumpsys -t 2 activity activities | awk -v target=" {args.package}/" '/topResumedActivity=|mResumedActivity:|mResumedActivity=/{{n++;if(index($0,target)>0)hit++}} END{{print "front=" (hit?"yes":(n?"no":"unknown"))}}'
echo "memc=$(settings get system nova_memc_status)"
echo "sr=$(settings get system nova_sr_status)"
echo "aux=$(settings get system gamecube_frame_interpolation_for_sr)"
echo "effective=$(settings get system gamecube_memc_effective)"
echo "watch=$(pidof com.vivo.gamewatch)"
dumpsys -t 2 content | grep -F 'settings/system/gamecube_frame_interpolation:'
echo "after=$(pidof {args.package})"
echo "end_request=$(settings get system gamecube_frame_interpolation)"''').splitlines()
        print(time.strftime('%H:%M:%S'),*parse_sample(lines),sep=' | ',flush=True)
        time.sleep(max(0,min(1, start+args.seconds-time.monotonic())))


if __name__ == '__main__':
    main()
