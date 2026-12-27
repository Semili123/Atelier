# Atelier 扩展示例

在设置 → 扩展 → 扩展库安装示例，再到已安装页启用。可导出 JSON，修改 id 和内容后从导入页添加。扩展以提示词和世界书条目的形式作用于所有角色的后续回复。

示例：

```json
{
  "version": 1,
  "id": "city-notes",
  "name": "城市设定",
  "description": "在提到车站时补充背景。",
  "prompt": "保持场景中的地理位置一致。",
  "worldInfo": [
    {
      "id": "station",
      "title": "中央车站",
      "keys": ["中央车站"],
      "content": "中央车站位于旧城区的东侧。",
      "order": 100,
      "enabled": true
    }
  ]
}
```

必填字段为 version、id、name，以及非空的 prompt 或 worldInfo。导入后默认关闭。相同 id 需先移除旧版。扩展支持关键词、常驻、附加关键词逻辑、概率、分组、注入位置等世界书字段。此版本使用声明式内容包，尚未提供运行第三方脚本的接口。
