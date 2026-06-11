#!/bin/bash
# ZipBox 引擎冒烟测试矩阵。依赖 /tmp/zb-fixtures(由开发会话准备)。
set -uo pipefail

ZB="$HOME/zipbox/.build/debug/zbcli"
FX=/tmp/zb-fixtures
WK=$(mktemp -d /tmp/zb-smoke.XXXXXX)
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); echo "  ✅ $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  ❌ $1"; }
check() { # check <名字> <命令...>:期望成功
    if "${@:2}" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi
}
check_fail() { # 期望失败且错误信息含关键字: check_fail <名字> <关键字> <命令...>
    local out; out=$("${@:3}" 2>&1)
    if [[ $? -ne 0 && "$out" == *"$2"* ]]; then ok "$1"; else bad "$1 (实际: $out)"; fi
}

echo "== 1. zip 无密码往返 =="
check "创建" $ZB create $WK/a.zip $FX/src
check "测试" $ZB test $WK/a.zip
rm -rf $WK/o1 && check "解压" $ZB extract $WK/a.zip -o $WK/o1
check "内容一致" diff -r $FX/src $WK/o1/src

echo "== 2. zip AES-256 加密 =="
check "创建(加密)" $ZB create $WK/b.zip -p "秘密pw123" $FX/src
rm -rf $WK/o2 && check "解压(正确密码)" $ZB extract $WK/b.zip -p "秘密pw123" -o $WK/o2
check "内容一致" diff -r $FX/src $WK/o2/src
check_fail "错误密码被拒" "密码" $ZB extract $WK/b.zip -p WRONG -o $WK/o2x
check_fail "无密码被拒" "密码" $ZB extract $WK/b.zip -o $WK/o2y
$ZB list $WK/b.zip | grep -q '^-\*' && ok "列目录标记加密" || bad "列目录标记加密"

echo "== 3. GBK 文件名 zip =="
/usr/bin/python3 - "$WK/gbk.zip" <<'EOF'
import zipfile, sys
zf = zipfile.ZipFile(sys.argv[1], 'w')
# 模拟 Windows 老压缩工具:GBK 字节流文件名,无 UTF-8 标志
name = '年度报告.txt'.encode('gbk').decode('cp437')
zf.writestr(name, 'gbk content')
zf.close()
EOF
$ZB list $WK/gbk.zip | grep -q '年度报告.txt' && ok "GBK 文件名正确解码" || bad "GBK 文件名正确解码 (实际: $($ZB list $WK/gbk.zip | tail -1))"

echo "== 4. 7z 无密码往返(libarchive)=="
check "创建" $ZB create $WK/c.7z $FX/src
rm -rf $WK/o4 && check "解压" $ZB extract $WK/c.7z -o $WK/o4
check "内容一致" diff -r $FX/src $WK/o4/src
7zz t $WK/c.7z >/dev/null 2>&1 && ok "7zz 互操作验证" || bad "7zz 互操作验证"

echo "== 5. 7z 加密往返(7zz 外挂)=="
check "创建(加密)" $ZB create $WK/d.7z -p "秘密pw123" $FX/src
rm -rf $WK/o5 && check "解压(正确密码)" $ZB extract $WK/d.7z -p "秘密pw123" -o $WK/o5
check "内容一致" diff -r $FX/src $WK/o5/src
check_fail "错误密码被拒" "密码" $ZB extract $WK/d.7z -p WRONG -o $WK/o5x
$ZB list $WK/d.7z -p "秘密pw123" | grep -q 'engine=7zz' && ok "路由到 7zz" || bad "路由到 7zz"

echo "== 6. 外部加密 7z(7zz 制造)=="
rm -rf $WK/o6 && check "内容加密:解压" $ZB extract $FX/enc-content.7z -p TestPass123 -o $WK/o6
check "内容一致" diff -r $FX/src $WK/o6/src
rm -rf $WK/o6b && check "文件名加密:解压" $ZB extract $FX/enc-headers.7z -p TestPass123 -o $WK/o6b
check "内容一致" diff -r $FX/src $WK/o6b/src
check_fail "文件名加密无密码→要密码" "密码" $ZB list $FX/enc-headers.7z

echo "== 7. rar 读取 =="
check "普通 rar5:列目录" $ZB list $FX/test_read_format_rar5_compressed.rar
rm -rf $WK/o7 && check "普通 rar5:解压" $ZB extract $FX/test_read_format_rar5_compressed.rar -o $WK/o7
# 语料中 d.txt 本身损坏(lsar -t 同样失败),只解 a/b/c
rm -rf $WK/o7b && check "加密 rar5:解压(unar)" $ZB extract $FX/test_read_format_rar5_encrypted.rar -p password -o $WK/o7b --only a.txt --only b.txt --only c.txt
grep -q "This is from a.txt" $WK/o7b/a.txt 2>/dev/null && ok "加密 rar5 内容正确" || bad "加密 rar5 内容正确"
check_fail "损坏条目如实报错" "失败" $ZB extract $FX/test_read_format_rar5_encrypted.rar -p password -o $WK/o7z
rm -rf $WK/o7c && check "文件名加密 rar5:解压" $ZB extract $FX/test_read_format_rar5_encrypted_filenames.rar -p password -o $WK/o7c
$ZB list $FX/test_read_format_rar5_encrypted_filenames.rar -p password | grep -q 'engine=lsar' && ok "文件名加密 rar 路由 lsar" || bad "文件名加密 rar 路由 lsar"
check_fail "文件名加密 rar 无密码→要密码" "密码" $ZB list $FX/test_read_format_rar5_encrypted_filenames.rar

echo "== 8. tar.gz 往返 =="
check "创建" $ZB create $WK/e.tar.gz $FX/src
rm -rf $WK/o8 && check "解压" $ZB extract $WK/e.tar.gz -o $WK/o8
check "内容一致" diff -r $FX/src $WK/o8/src

echo "== 9. 选择性解压 =="
rm -rf $WK/o9 && check "只解压子目录" $ZB extract $WK/a.zip -o $WK/o9 --only "src/子目录"
[[ -f "$WK/o9/src/子目录/inner.txt" && ! -e "$WK/o9/src/bin.dat" ]] && ok "选择正确" || bad "选择正确"

echo "== 10. zip-slip 防护 =="
/usr/bin/python3 - "$WK/evil.zip" <<'EOF'
import zipfile, sys
zf = zipfile.ZipFile(sys.argv[1], 'w')
zf.writestr('../../evil.txt', 'pwned')
zf.writestr('ok.txt', 'fine')
zf.close()
EOF
rm -rf $WK/o10 && $ZB extract $WK/evil.zip -o $WK/o10 >/dev/null 2>&1
[[ ! -e "$WK/evil.txt" && ! -e "/tmp/evil.txt" && -f "$WK/o10/ok.txt" ]] && ok "恶意路径被拦截" || bad "恶意路径被拦截"

echo
echo "结果: $PASS 通过, $FAIL 失败 (工作目录 $WK)"
[[ $FAIL -eq 0 ]]
