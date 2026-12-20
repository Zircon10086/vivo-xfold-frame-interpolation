#!/system/bin/sh
# 旧版直接拷贝目录会跳过机型检查和安装时资源分派，不能用于 v2。
echo '请使用 KernelSU 管理器安装 Release 中的完整 ZIP。' >&2
exit 1
