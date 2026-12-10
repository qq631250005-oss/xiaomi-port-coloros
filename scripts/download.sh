#!/bin/bash
set -e
BASE_URL=$1
COLOROS_URL=$2
MIN_BYTES=$((1024*1024*1024))
mkdir -p work/download
cd work/download

# 已有完整文件（例如命中 Actions 缓存）就跳过下载
get_if_missing() {
  local url=$1 out=$2
  if [ -f "$out" ]; then
    local sz
    sz=$(stat -c %s "$out" 2> /dev/null || echo 0)
    if [ "$sz" -gt "$MIN_BYTES" ]; then
      echo ">>> 已存在 $out ($((sz/1024/1024)) MB)，跳过下载"
      return 0
    fi
    echo ">>> $out 不完整（$sz 字节），重下"
    rm -f "$out"
  fi
  aria2c -x16 -s16 --file-allocation=none "$url" -o "$out"
}

echo ">>> 下载底包"
get_if_missing "$BASE_URL" base.zip
echo ">>> 下载 ColorOS 包"
get_if_missing "$COLOROS_URL" coloros.zip
ls -lh
