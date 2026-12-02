#!/usr/bin/env bash
# ติดตั้งทุก skill ใน skills/ และทุก rule ใน claude-md/ ลงใน ~/.claude ของเครื่องนี้
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CLAUDE_DIR="${CLAUDE_DIR:-$HOME/.claude}"
STAMP="$(date +%Y%m%d%H%M%S)"

# --- skills: ทุกโฟลเดอร์ใน skills/ ที่มี SKILL.md ---
mkdir -p "$CLAUDE_DIR/skills"
for src in "$HERE"/skills/*/; do
  [ -f "$src/SKILL.md" ] || continue
  name="$(basename "$src")"
  dest="$CLAUDE_DIR/skills/$name"
  if [ -e "$dest" ]; then
    # เก็บไว้นอก skills/ ไม่งั้น Claude จะโหลดเป็น skill ซ้ำ
    mkdir -p "$CLAUDE_DIR/skill-backups"
    backup="$CLAUDE_DIR/skill-backups/$name-$STAMP"
    mv "$dest" "$backup"
    echo "• skill $name เดิมย้ายไปที่ $backup"
  fi
  cp -R "${src%/}" "$CLAUDE_DIR/skills/"
  echo "✓ ติดตั้ง skill $name"
done

# --- rules: ทุกไฟล์ใน claude-md/*.md ต่อท้าย CLAUDE.md ถ้ายังไม่มีหัวข้อแรกของไฟล์ ---
touch "$CLAUDE_DIR/CLAUDE.md"
for rule in "$HERE"/claude-md/*.md; do
  [ -f "$rule" ] || continue
  heading="$(grep -m1 '^#' "$rule" || true)"
  if [ -z "$heading" ]; then
    echo "! ข้าม $(basename "$rule"): ไม่มีหัวข้อ (#) ให้ใช้ตรวจว่าติดตั้งแล้วหรือยัง"
    continue
  fi
  if grep -qxF "$heading" "$CLAUDE_DIR/CLAUDE.md"; then
    echo "• มี \"$heading\" ใน CLAUDE.md อยู่แล้ว — ไม่ได้แก้ (เทียบกับ claude-md/$(basename "$rule") เองถ้าต้องการอัปเดต)"
  else
    { [ -s "$CLAUDE_DIR/CLAUDE.md" ] && printf '\n'; cat "$rule"; } >> "$CLAUDE_DIR/CLAUDE.md"
    echo "✓ เพิ่ม \"$heading\" ต่อท้าย CLAUDE.md"
  fi
done
