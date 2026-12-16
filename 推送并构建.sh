#!/usr/bin/env bash
# 一键：把本工程推送到你的 GitHub 仓库并触发未签名 IPA 构建。
# 前置条件：本机 git 已能向 GitHub 推送（gh auth login 或配置了有 repo 写权限的凭据）。
set -euo pipefail

REPO_OWNER="wenming316"
REPO_NAME="owluna-notes"      # 若仓库不存在，脚本会引导你先在网页创建同名空仓库
BRANCH="main"

echo "==> 当前目录：$(pwd)"
command -v git >/dev/null || { echo "缺少 git"; exit 1; }

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "请在 OwlLuna 工程目录内运行本脚本"; exit 1
fi

echo "==> 提交本地改动（如有）"
if [ -z "$(git config user.name)" ]; then git config user.name "$REPO_OWNER"; fi
if [ -z "$(git config user.email)" ]; then git config user.email "$REPO_OWNER@users.noreply.github.com"; fi
git add -A
git commit -m "OwlLuna iOS: CEB/DOCX/TXT 导入 + WebDAV 备份 + 自定义 AI + 折叠屏 + iOS16.6 构建" || echo "无新改动"

echo "==> 设置远程"
git remote remove origin 2>/dev/null || true
git remote add origin "https://github.com/${REPO_OWNER}/${REPO_NAME}.git"

echo "==> 推送"
git branch -M "$BRANCH"
if git push -u origin "$BRANCH"; then
  echo "推送成功"
else
  echo "推送失败：请确认 (1) git 已登录且有该仓库写权限；(2) ${REPO_OWNER}/${REPO_NAME} 已存在。"
  echo "可在 https://github.com/new 先创建同名空仓库后重试。"
  exit 1
fi

echo ""
echo "==> 构建已由 push 自动触发（build-unsigned-ipa.yml）"
echo "    进度： https://github.com/${REPO_OWNER}/${REPO_NAME}/actions"
echo "    完成后在本次运行的 Artifacts 下载 OwlLuna-unsigned-IPA-ios16.6，"
echo "    解压得到未签名 IPA，用 Sideloadly / AltStore / 爱思助手以个人 Apple ID 自签安装。"
