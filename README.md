# share-skill

ชุด skill + rule ของ Claude Code สำหรับติดตั้งบนเครื่องอื่น ตอนนี้มี `nextjs-structure`: วางโครง Next.js App Router แบบ **Feature-first Layered Architecture**
- **Feature-first:** แบ่งโฟลเดอร์ตาม feature ก่อน (`features/<side>/<feature>/`)
- **Layered:** ภายในแต่ละ feature แบ่งชั้น `action → service → repository` และ `domain` สำหรับกฎล้วน (คล้าย controller–service–repository ฝั่ง backend)

```
share-skill/
├── install.sh                      ← ติดตั้งให้อัตโนมัติ
├── claude-md/nextjs-rule.md        ← rule ที่ต่อท้าย ~/.claude/CLAUDE.md
└── skills/nextjs-structure/
    ├── SKILL.md                    ← แนวทางหลัก (Claude โหลดเมื่อเกี่ยวข้อง)
    └── references/
        ├── architecture-rules.md   ← กฎเต็ม (ชนะ SKILL.md ถ้าขัดกัน)
        ├── api.md                  ← กรณี Next เป็น frontend ของ backend API (TanStack Query, token ใน cookie)
        └── restructuring.md        ← ESLint config + ขั้นตอนย้ายโปรเจกต์เดิม
```

## ทำไมต้องมีทั้งสองส่วน

- **skill** = เนื้อหาแนวทาง Claude โหลดเองเมื่อเห็นว่างานเกี่ยว (ดูจาก description)
- **rule** ใน `~/.claude/CLAUDE.md` = บังคับให้โหลด skill ก่อนสร้าง/แยก/ย้ายไฟล์ ทุกครั้ง ไม่ต้องรอ Claude นึกเอง

ใช้แค่ skill ก็ได้ แต่ Claude อาจไม่เรียกในบางงาน

## ติดตั้ง

```bash
./install.sh
```

- copy **ทุกโฟลเดอร์ใน `skills/` ที่มี `SKILL.md`** ไปที่ `~/.claude/skills/<ชื่อ>/` (ถ้ามีของเดิมจะย้ายไปเก็บที่ `~/.claude/skill-backups/` ก่อน)
- ต่อท้าย **ทุกไฟล์ใน `claude-md/*.md`** ลงใน `~/.claude/CLAUDE.md` เฉพาะเมื่อยังไม่มีหัวข้อแรกของไฟล์นั้น (เช่น `## Next.js (App Router)`) → รันซ้ำได้ ไม่เพิ่มซ้ำ

ติดตั้งเอง:

```bash
mkdir -p ~/.claude/skills
cp -R skills/nextjs-structure ~/.claude/skills/
cat claude-md/nextjs-rule.md >> ~/.claude/CLAUDE.md
```

## เพิ่ม skill ใหม่เข้าชุด

1. วางโฟลเดอร์ไว้ที่ `skills/<ชื่อ>/` ต้องมี `SKILL.md` (ชื่อโฟลเดอร์ควรตรงกับ `name:` ใน frontmatter)
2. ถ้าอยากบังคับให้โหลด เพิ่ม `claude-md/<ชื่อ>.md` ที่ขึ้นต้นด้วยหัวข้อ `## ...` ที่ไม่ซ้ำกับหัวข้ออื่นใน CLAUDE.md
3. `install.sh` จะหยิบไปเองโดยไม่ต้องแก้สคริปต์

## ใช้เฉพาะโปรเจกต์เดียว (แชร์ให้ทีมผ่าน git)

```bash
mkdir -p <project>/.claude/skills
cp -R skills/nextjs-structure <project>/.claude/skills/
# แล้วใส่เนื้อหา claude-md/nextjs-rule.md ลงใน <project>/CLAUDE.md
```

## ตรวจว่าใช้ได้

เปิด Claude Code ใหม่ แล้วพิมพ์ `/nextjs-structure` หรือถามว่า "skill nextjs-structure มีไหม"

## หมายเหตุ

- CLAUDE.md ของโปรเจกต์ชนะ rule นี้ถ้าขัดกัน
- อัปเดตทีหลัง: copy โฟลเดอร์ `skills/nextjs-structure` ทับ แล้วเทียบ `nextjs-rule.md` กับ `~/.claude/CLAUDE.md` เอง (install.sh ไม่แก้ rule ที่มีอยู่แล้ว)
