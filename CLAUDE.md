@AGENTS.md

补充提醒：每次代码迭代完成后，必须在结束前确认已执行 `python3 scripts/iterate_release.py`（或让 post-commit / Stop 钩子自动完成）并运行 `python3 scripts/check_release_needed.py` 通过。不要手动复制 `.app` 或手动删除版本包。
