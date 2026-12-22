#!/usr/bin/env bash
# JEF-AN00 构建入口：在 IonStack-EBG 源码树的 lion-port/ 下运行。
set -e
cd "$(dirname "$0")"
export TARGET=JEF-AN00
exec bash build_oxf_an00.sh "$@"
