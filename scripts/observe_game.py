"""Read-only ADB samples. No su, settings changes, restarts, taps or persistent device files."""
import argparse
import re
import shutil
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description='前台实测：检查插帧请求是否属于目标进程及 GameWatch 是否监听。')
    parser.add_argument('package', nargs='?', default='com.android.camera')
    parser.add_argument('--serial')
    parser.add_argument('--seconds', type=int, default=45)
    parser.add_argument('--adb', default=shutil.which('adb'))
    args = parser.parse_args()
    if not args.adb:
        parser.error('请把 adb 加入 PATH 或用 --adb 指定路径')
    if not re.fullmatch(r'[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)+', args.package) or not 1 <= args.seconds <= 300:
        parser.error('需要应用包名和 1–300 秒采样时间')
    adb = [args.adb] + (['-s', args.serial] if args.serial else []) + ['shell', '-T']

    def read(command):
        return subprocess.check_output(adb + [command], timeout=9).decode('utf8', 'replace').strip()

    if read('getprop ro.vivo.product.model') not in ('PD2266', 'PD2337'):
        raise SystemExit('设备不匹配')
    print('target:', args.package, 'time | target PID | requested | same PID & open | effective | GW PID | GW observer')
    start = time.monotonic()
    while time.monotonic() - start < args.seconds:
        lines = read(f'''echo "target=$(pidof {args.package})"
echo "request=$(settings get system gamecube_frame_interpolation)"
echo "effective=$(settings get system gamecube_memc_effective)"
echo "watch=$(pidof com.vivo.gamewatch)"
dumpsys -t 2 content | grep -F 'settings/system/gamecube_frame_interpolation:'; :''').splitlines()
        values = dict(line.split('=', 1) for line in lines if re.match('^(target|request|effective|watch)=',line))
        pids = values.get('target','').split()
        request = values.get('request','?'); fields = request.split(':')
        match = 'unknown' if len(fields) < 5 else ('yes' if fields[0]=='1' and fields[2] in pids else 'no')
        gw = values.get('watch','')
        seen = [m.group(1) for line in lines if (m:=re.search(r'settings/system/gamecube_frame_interpolation:\s+pid=(\d+)\b',line))]
        listener = 'unknown' if not seen or not gw else ('yes' if gw in seen else 'no')
        print(time.strftime('%H:%M:%S'), ','.join(pids) or '-', request, match, values.get('effective','?'), gw or '-',listener,sep=' | ',flush=True)
        time.sleep(1)


if __name__ == '__main__':
    main()
