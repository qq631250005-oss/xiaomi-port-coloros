#!/bin/bash
set -e
cd work

# 注意：不能用 `[ A ] && [ B ] && cp` 这种结尾的判断链。
# 条件不成立时整条链返回 1，配合 set -e 会把整个 job 直接撞死（第 10 步就是这么挂的）。
mkdir -p coloros/merged_my
for p in my_product my_stock my_heytap my_carrier my_company my_preload; do
  if [ -d "coloros/$p" ]; then
    cp -a "coloros/$p/." coloros/merged_my/ 2> /dev/null || true
  fi
done

if [ -d base/system_ext ] && [ ! -d coloros/system_ext ]; then
  echo ">>> 供体缺 system_ext，用底包补齐"
  cp -a base/system_ext coloros/system_ext || true
fi

if [ -d base/apex ] && [ -d coloros/system_ext/apex ]; then
  echo ">>> 合并 apex"
  cp -a base/apex/. coloros/system_ext/apex/ 2> /dev/null || true
fi

for f in group passwd; do
  if [ -f "base/vendor/etc/$f" ] && [ -d coloros/vendor/etc ]; then
    cp -f "base/vendor/etc/$f" "coloros/vendor/etc/$f" || true
  fi
done

echo ">>> 合并分区完成"
ls -d coloros/*/ 2> /dev/null | head -30 || true
