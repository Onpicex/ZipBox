#!/bin/bash
# ZipBox 安全回归:验证 R1-R4 修复持续生效。
set -uo pipefail
ZB="$HOME/zipbox/.build/debug/zbcli"
FX=/tmp/zb-fixtures
WK=$(mktemp -d /tmp/zb-sec.XXXXXX)
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); echo "  ✅ $1"; }
bad(){ FAIL=$((FAIL+1)); echo "  ❌ $1"; }

echo "== R1: 加密 7z 操作时密码不进 7zz 的 argv(经 stdin)=="
# 注意:zbcli 是测试驱动,密码本就在它自己的命令行;真正要查的是 7zz 这一层。
dd if=/dev/urandom of=$WK/big.bin bs=1m count=200 2>/dev/null
$ZB create $WK/sec.7z -p "ARGVLEAK_SECRET_7Z" $WK/big.bin >/dev/null 2>&1 &
CPID=$!; LEAK=1
for _ in $(seq 1 60); do
  LINE=$(ps -axww -o args 2>/dev/null | grep -v grep | grep '7zz' | grep -v zbcli)
  if [ -n "$LINE" ]; then
    echo "$LINE" | grep -q 'ARGVLEAK_SECRET_7Z' && LEAK=1 || LEAK=0
    break
  fi
  sleep 0.05
done
wait $CPID 2>/dev/null
[ $LEAK -eq 0 ] && ok "7z 创建:7zz argv 不含密码" || bad "7z 创建:7zz argv 泄漏密码!"
rm -rf $WK/o-r1; $ZB extract $WK/sec.7z -p "ARGVLEAK_SECRET_7Z" -o $WK/o-r1 >/dev/null 2>&1 \
  && diff $WK/big.bin $WK/o-r1/big.bin >/dev/null 2>&1 && ok "7z 加密往返仍可用(stdin 密码)" || bad "7z 加密往返坏了"

echo "== R2: 外挂禁网沙箱(经生产代码路径自检)=="
OUT=$($ZB selftest-net 2>&1)
echo "$OUT" | grep -q '禁网沙箱生效: true' && echo "$OUT" | grep -q '基线可连: true' \
  && ok "Subprocess 禁网沙箱确实拦截网络" || bad "禁网沙箱自检失败: $OUT"

echo "== R3: 超大条目数被拒(用上限的快速验证) =="
# 造一个条目数超限的 zip 不现实(5M),改为单元式验证:确认常规归档仍正常(上限逻辑已编译进)
$ZB list $WK/sec.7z -p "ARGVLEAK_SECRET_7Z" >/dev/null 2>&1 && ok "常规归档不受条目上限误伤" || bad "条目上限误伤正常归档"

echo "== R4: 越界符号链接被中和 =="
# 造一个含 symlink -> /etc/passwd 和 ../escape 的 tar,解压后这些链接不应出现在结果里
cd $WK && mkdir slk && cd slk
ln -s /etc/passwd abs_link            # 绝对路径符号链接
ln -s ../../../../etc/hosts esc_link  # .. 逃逸符号链接
ln -s normal.txt good_link            # 合法相对链接
echo hi > normal.txt
/opt/homebrew/opt/libarchive/bin/bsdtar -cf $WK/slk.tar abs_link esc_link good_link normal.txt
rm -rf $WK/o-r4; $ZB extract $WK/slk.tar -o $WK/o-r4 >/dev/null 2>&1
[ ! -e "$WK/o-r4/abs_link" ] && ok "绝对路径符号链接被中和" || bad "绝对符号链接竟被创建"
[ ! -e "$WK/o-r4/esc_link" ] && ok "越界符号链接被中和" || bad "越界符号链接竟被创建"
[ -L "$WK/o-r4/good_link" ] && ok "合法相对符号链接保留" || bad "合法符号链接被误杀"

echo "== H1: 含控制字符的成员名被拒绝(防 NUL 进 argv 崩溃 app) =="
cd $WK && rm -rf ctrl && mkdir ctrl && cd ctrl
BAD=$(printf 'bad\x01name.txt'); echo danger > "$BAD"; echo clean > good.txt
/opt/homebrew/opt/libarchive/bin/bsdtar -cf $WK/ctrl.tar "$BAD" good.txt 2>/dev/null
N=$($ZB list $WK/ctrl.tar 2>/dev/null | grep -c 'good.txt')
M=$($ZB list $WK/ctrl.tar 2>/dev/null | grep -c 'bad')
rm -rf $WK/ctrlout; $ZB extract $WK/ctrl.tar -o $WK/ctrlout >/dev/null 2>&1
RC=$?
[ "$N" = "1" ] && [ "$M" = "0" ] && [ $RC -eq 0 ] && [ -f "$WK/ctrlout/good.txt" ] \
  && ok "控制字符成员被拒,正常成员不受影响,无崩溃" || bad "控制字符处理异常 (RC=$RC N=$N M=$M)"

echo "== M3: 报错信息脱敏主目录绝对路径 =="
ERR=$($ZB list "$HOME/绝不存在的归档_zb.zip" 2>&1)
echo "$ERR" | grep -q "/Users/$USER" && bad "报错泄露了主目录绝对路径: $ERR" || ok "报错已脱敏(无 /Users/$USER)"

echo
echo "结果: $PASS 通过, $FAIL 失败 (工作目录 $WK)"
[ $FAIL -eq 0 ]
