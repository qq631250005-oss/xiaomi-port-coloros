#!/bin/bash
set -e
cd work

echo ">>> 删除 AVB"
find coloros/ -name "fstab*" -type f 2> /dev/null | while read -r f; do
  sed -i -E -e 's/,avb_keys=[^ ]*//g' -e 's/,avb=[^ ]*//g' -e 's/,verify[^ ]*//g' "$f" || true
done
find coloros/ -name "vbmeta*" -delete 2> /dev/null || true

# ---------- 序列号 ----------
if [ "${PATCH_OPENID:-true}" = "true" ]; then
  SERIAL="${SERIAL_NO:-}"
  if [ -z "$SERIAL" ] && [ -f base/system/build.prop ]; then
    SERIAL=$(grep -m1 'ro.serialno=' base/system/build.prop 2> /dev/null | cut -d= -f2 || true)
  fi
  if [ -n "$SERIAL" ] && [ -f coloros/vendor/build.prop ]; then
    for prop in vendor.gsm.serial gsm.serial; do
      if ! grep -q "^${prop}=" coloros/vendor/build.prop 2> /dev/null; then
        echo "${prop}=${SERIAL}" >> coloros/vendor/build.prop
      fi
    done
    echo "  序列号已写入: $SERIAL"
  else
    echo "  警告: 未取到序列号或 vendor/build.prop 不存在，跳过"
  fi
fi

# ---------- 挖孔位置 ----------
if [ -n "${PUNCH_HOLE_POSITION:-}" ] && [ -f coloros/my_product/build.prop ]; then
  if ! grep -q 'ro.oplus.display.screenhole.position' coloros/my_product/build.prop 2> /dev/null; then
    echo "ro.oplus.display.screenhole.position=${PUNCH_HOLE_POSITION}" >> coloros/my_product/build.prop
    echo "  挖孔位置已写入: ${PUNCH_HOLE_POSITION}"
  fi
fi

# ---------- SELinux 策略 ----------
if [ "${REPLACE_SELINUX:-false}" = "true" ]; then
  for dir in system/etc/selinux system_ext/etc/selinux product/etc/selinux vendor/etc/selinux; do
    if [ -d "base/$dir" ] && [ -d "coloros/$dir" ]; then
      rm -rf "coloros/$dir"
      cp -a "base/$dir" "coloros/$dir"
    fi
  done
fi

# ---------- first_api_level ----------
if [ "${PATCH_FIRST_API_LEVEL:-true}" = "true" ]; then
  BASE_API=""
  if [ -f base/system/build.prop ]; then
    BASE_API=$(grep -m1 'ro.product.first_api_level=' base/system/build.prop 2> /dev/null | cut -d= -f2 || true)
  fi
  if [ -n "$BASE_API" ] && [ -f coloros/system/build.prop ]; then
    if ! grep -q 'ro.product.first_api_level=' coloros/system/build.prop 2> /dev/null; then
      echo "ro.product.first_api_level=${BASE_API}" >> coloros/system/build.prop
      echo "  first_api_level 已写入: ${BASE_API}"
    fi
  fi
fi

# ---------- 额外补丁（目录存在且确实有 .sh 才跑） ----------
if [ -d "../config/patches" ]; then
  for p in ../config/patches/*.sh; do
    if [ -f "$p" ]; then
      bash "$p"
    fi
  done
fi

echo ">>> 机型补丁完成"
