import Foundation

/// 随酒馆分发的内置插件：清单与入口脚本在首次启动时写入 `data/plugins/<id>/`。
/// 内置插件和第三方插件走同一套 JSContext 宿主、权限沙盒与声明式面板。
enum PluginBuiltins {
    struct Builtin {
        let manifest: PluginManifest
        let js: String
    }

    static var all: [Builtin] {
        var dice = PluginManifest(id: "dsh-dice", name: "命运之骰", version: "1.1.0")
        dice.builtin = true
        dice.author = "Atelier"
        dice.icon = "die.face.5"
        dice.group = "插件"
        dice.detail = "四骰制检定面板（2d6 / d10 / d20 / d100）：五档难度、技能加值、修正、对抗交锋、实力碾压免骰、自由骰表达式与宿命序列骰带；规则内核移植自 dsh-tavern-fate-dice（MIT）。"
        dice.permissions = PluginPermissions(network: [], storage: true, readLibrary: false, writeData: false, promptInject: false, modelCall: false)

        var damper = PluginManifest(id: "narrative-damper", name: "叙事阻尼器", version: "1.1.0")
        damper.builtin = true
        damper.author = "Atelier"
        damper.icon = "dial.medium"
        damper.group = "插件"
        damper.detail = "检测最近文本里的套路化表达与高频重复用词，在每轮提示词中注入叙事约束，并在回复生成后记录命中历史。"
        damper.permissions = PluginPermissions(network: [], storage: true, readLibrary: true, writeData: false, promptInject: true, modelCall: false)

        var compass = PluginManifest(id: "story-compass", name: "剧情罗盘", version: "1.1.0")
        compass.builtin = true
        compass.author = "Atelier"
        compass.icon = "safari"
        compass.group = "插件"
        compass.detail = "多路线剧情罗盘：明线直接注入、暗线以盲盒形式隐藏并在揭晓前只给伏笔提示；支持盲盒随机揭晓、完成与清理。"
        compass.permissions = PluginPermissions(network: [], storage: true, readLibrary: true, writeData: false, promptInject: true, modelCall: false)

        var memory = PluginManifest(id: "dsh-memorybook", name: "记忆簿", version: "1.0.0")
        memory.builtin = true
        memory.author = "Atelier"
        memory.icon = "book.closed.fill"
        memory.group = "插件"
        memory.detail = "查看本会话的剧情摘要与长期事实记忆，可手动记下一条新事实（直接写入当前会话记忆簿）。"
        memory.permissions = PluginPermissions(network: [], storage: true, readLibrary: true, writeData: true, promptInject: false, modelCall: false)

        var achievements = PluginManifest(id: "atelier-achievements", name: "成就", version: "1.0.0")
        achievements.builtin = true
        achievements.author = "Atelier"
        achievements.icon = "trophy.fill"
        achievements.group = "插件"
        achievements.detail = "在回复完成后统计回复轮数、累计字数与对白数，解锁 5 项本地成就；数据只保存在插件自己的 storage.json。"
        achievements.permissions = PluginPermissions(network: [], storage: true, readLibrary: false, writeData: false, promptInject: true, modelCall: false)

        return [
            Builtin(manifest: dice, js: diceJS),
            Builtin(manifest: damper, js: damperJS),
            Builtin(manifest: compass, js: compassJS),
            Builtin(manifest: memory, js: memoryBookJS),
            Builtin(manifest: achievements, js: achievementsJS)
        ]
    }

    private static let diceJS = #"""
    (function(){
      var DIFF = { '极易': 'trivial', '容易': 'easy', '中等': 'moderate', '困难': 'hard', '极难': 'extreme' };
      exports.panel = {
        title: '命运之骰',
        icon: 'die.face.5',
        description: '四骰制真骰检定由宿主 CSPRNG 裁定：2d6 / 1d10 / 1d20 / 1d100，五档结果（大成功 / 成功 / 代价成功 / 失败 / 大失败）。',
        controls: [
          { type: 'picker', id: 'rule', label: '检定骰制', options: ['2d6', 'd10', 'd20', 'd100'], default: '2d6' },
          { type: 'picker', id: 'difficulty', label: '难度', options: ['极易', '容易', '中等', '困难', '极难'], default: '中等' },
          { type: 'picker', id: 'checkType', label: '检定类型', options: ['普通检定', '对抗交锋'], default: '普通检定' },
          { type: 'text', id: 'skillName', label: '检定名称（如 侦查 / 说服）', default: '侦查' },
          { type: 'stepper', id: 'skillBonus', label: '技能加值', min: -20, max: 100, step: 1, default: '0' },
          { type: 'stepper', id: 'modifier', label: '情景修正', min: -8, max: 8, step: 1, default: '0' },
          { type: 'stepper', id: 'customTarget', label: '自定义目标（0 = 按难度表）', min: 0, max: 99, step: 1, default: '0' },
          { type: 'text', id: 'rivalBonus', label: '对手加值（对抗交锋用，留空按难度）', default: '' },
          { type: 'picker', id: 'forceRoll', label: '实力碾压免骰', options: ['允许免骰', '强制掷骰'], default: '允许免骰' },
          { type: 'text', id: 'expression', label: '自由骰表达式（如 2d6+1、3d6、d20）', default: '2d6+1' }
        ],
        actions: [
          { id: 'refresh', label: '刷新记录' },
          { id: 'roll', label: '检定掷骰', primary: true },
          { id: 'rollExpr', label: '掷自由骰' },
          { id: 'tape', label: '预掷宿命带' }
        ],
        fields: [
          { id: 'result', label: '结果' },
          { id: 'detail', label: '明细与记录', multiline: true }
        ]
      };
      function history() { var h = Atelier.storage.get('history', []); return Array.isArray(h) ? h : []; }
      function pushHistory(line) { var h = history(); h.unshift(new Date().toISOString().slice(11, 19) + ' ' + line); if (h.length > 10) h = h.slice(0, 10); Atelier.storage.set('history', h); }
      function stamp() { return new Date().toISOString().slice(11, 19); }
      exports.actions = {
        refresh: function(state) {
          var h = history();
          return { state: state, fields: { result: state.lastResult || '—', detail: h.length ? h.join('\n') : '还没有掷骰记录。' } };
        },
        roll: function(state) {
          var opts = {
            rule: state.rule || '2d6',
            difficulty: DIFF[state.difficulty] || 'moderate',
            checkName: String(state.skillName || '').trim() || '行动',
            skillBonus: Number(state.skillBonus) || 0,
            modifier: Number(state.modifier) || 0,
            customTarget: (Number(state.customTarget) || 0) > 0 ? Number(state.customTarget) : null,
            checkType: state.checkType === '对抗交锋' ? 'contest' : 'normal',
            rivalBonus: String(state.rivalBonus == null ? '' : state.rivalBonus).trim() === '' ? null : Number(state.rivalBonus),
            forceRoll: state.forceRoll === '强制掷骰',
            allowAutoSuccess: state.forceRoll !== '强制掷骰'
          };
          var r = Atelier.host('fate.roll', opts);
          if (!r || r.error || r.ok === false) {
            return { state: state, fields: { result: '裁定失败', detail: (r && r.error) || '宿主未返回结果' }, toast: '裁定失败' };
          }
          var resultText = String(r.tierLabel || '结果');
          if (r.checkType === 'contest' && typeof r.margin === 'number') resultText += '（对抗 ' + (r.margin >= 0 ? '+' : '') + r.margin + '）';
          if (r.checkType !== 'auto') resultText += ' · ' + r.total + '/' + r.target;
          state.lastResult = resultText;
          pushHistory(String(r.detail || ''));
          var h = history();
          return { state: state, fields: { result: resultText, detail: String(r.detail || '') + '\n\n—— 最近记录 ——\n' + h.join('\n') }, toast: String(r.detail || resultText) };
        },
        rollExpr: function(state) {
          var r = Atelier.host('fate.expression', { expression: String(state.expression || '') });
          if (!r || r.error || r.ok === false) {
            return { state: state, fields: { result: '表达式无效', detail: (r && r.error) || '请写成如 2d6+1、1d20、d100 的形式' }, toast: '表达式无效' };
          }
          var line = r.detail + ' = ' + r.total;
          state.lastResult = line;
          pushHistory(line);
          return { state: state, fields: { result: String(r.total), detail: line + '\n\n—— 最近记录 ——\n' + history().join('\n') }, toast: line };
        },
        tape: function(state) {
          var r = Atelier.host('fate.tape', { rule: state.rule || '2d6', count: 6, startIndex: 1 });
          if (!r || r.error || r.ok === false) {
            return { state: state, fields: { result: '预掷失败', detail: (r && r.error) || '宿主未返回骰带' }, toast: '预掷失败' };
          }
          var lines = (r.slots || []).map(function(s) {
            return s.symbol + ' [' + (s.dice || []).join(', ') + '] = ' + s.rawTotal;
          });
          var text = '宿命序列（' + r.rule + '，' + lines.length + ' 格）：\n' + lines.join('\n') + '\n\n模型正文可用 <!-- fate-dice-tape: ① check=侦查 diff=hard mod=2 --> 从 ① 起顺位取骰。';
          return { state: state, fields: { result: '已预掷 ' + lines.length + ' 格', detail: text }, toast: '已预掷宿命带（' + r.rule + '）' };
        }
      };
    })();
    """#

    private static let damperJS = #"""
    (function(){
      exports.panel = {
        title: '叙事阻尼器',
        icon: 'dial.medium',
        description: '检测最近文本里的套路化表达与高频重复用词，在下一轮提示词中注入叙事约束，并在回复生成后记录命中历史。',
        controls: [
          { type: 'picker', id: 'level', label: '阻尼强度', options: ['关', '轻', '中', '强'], default: '中' },
          { type: 'textarea', id: 'extra', label: '自定义禁用表达（每行一条）', default: '' }
        ],
        actions: [
          { id: 'refresh', label: '刷新' },
          { id: 'save', label: '保存设置', primary: true }
        ],
        fields: [
          { id: 'preview', label: '当前生效强度与命中记录', multiline: true }
        ]
      };
      var LEVELS = {
        '轻': '轻度：保持句式多样，避免重复的拟声与情绪套句。',
        '中': '中度：禁止用「嘴角微微上扬」「眼中闪过一丝」「不由自主」「仿佛时间静止」等套话堆砌情绪，用具体动作与场景细节表达。',
        '强': '强度：严格节制形容与情绪直接陈述，禁止套路化比喻，优先动作、环境细节与留白。'
      };
      var CLICHES = [
        { re: /嘴角.{0,4}(微微|轻轻)?上扬|勾起.{0,3}弧度/, tip: '「嘴角上扬 / 勾起弧度」' },
        { re: /眼中闪过|眼眸里闪过|眼底闪过|眸色.{0,3}一暗/, tip: '「眼中闪过 / 眸色一暗」' },
        { re: /不由自主|情不自禁|不受控制地/, tip: '「不由自主 / 情不自禁」' },
        { re: /仿佛时间(都)?静止|时间仿佛/, tip: '「时间静止」' },
        { re: /空气(仿佛|似乎|一下子)?凝固/, tip: '「空气凝固」' },
        { re: /深吸了?一口气/, tip: '「深吸一口气」' },
        { re: /一丝.{0,4}(不易察觉的)?(笑意|尴尬|慌乱)/, tip: '「一丝…」' },
        { re: /不由得|忍不住/, tip: '「不由得 / 忍不住」' },
        { re: /心跳(漏了)?(一)?拍|小鹿乱撞/, tip: '「心跳漏拍」' },
        { re: /眼神(变得)?(复杂|深邃|幽深)|目光(变得)?(复杂|深邃)/, tip: '「眼神复杂 / 深邃」' },
        { re: /声音(变得)?(低沉|沙哑|磁性地)/, tip: '「声音低沉 / 沙哑」' },
        { re: /身体(不由自主地)?(一僵|微微颤抖|僵住)/, tip: '「身体一僵 / 颤抖」' }
      ];
      var FILLERS = [
        { word: '仿佛', limit: 3, tip: '「仿佛」' },
        { word: '似乎', limit: 3, tip: '「似乎」' },
        { word: '微微', limit: 3, tip: '「微微」' },
        { word: '缓缓', limit: 3, tip: '「缓缓」' },
        { word: '轻轻', limit: 3, tip: '「轻轻」' },
        { word: '然后', limit: 3, tip: '「然后」' },
        { word: '接着', limit: 2, tip: '「接着」' }
      ];
      function level() { var v = Atelier.storage.get('level', '中'); return LEVELS[v] ? v : '中'; }
      function extraLines() { var v = Atelier.storage.get('extra', ''); return String(v || '').split('\n').map(function(s){ return s.trim(); }).filter(Boolean); }
      function history() { var h = Atelier.storage.get('hits', []); return Array.isArray(h) ? h : []; }
      function pushHit(entry) { var h = history(); h.unshift(entry); if (h.length > 10) h = h.slice(0, 10); Atelier.storage.set('hits', h); }
      function detect(text) {
        var hits = [];
        CLICHES.forEach(function(c){ if (c.re.test(text)) hits.push(c.tip); });
        extraLines().forEach(function(line){ if (line && text.indexOf(line) >= 0) hits.push('「' + line + '」'); });
        FILLERS.forEach(function(f) {
          var count = text.split(f.word).length - 1;
          if (count >= f.limit) hits.push(f.tip + '×' + count);
        });
        return hits;
      }
      function preview(lv) {
        if (lv === '关') return '已关闭：不会注入任何约束。';
        var lines = ['当前强度：' + lv, LEVELS[lv]];
        if (extraLines().length) lines.push('自定义禁用：' + extraLines().join('、'));
        var h = history();
        lines.push('');
        lines.push(h.length ? '—— 最近回复命中记录 ——\n' + h.join('\n') : '最近回复里还没有命中套路表达。');
        return lines.join('\n');
      }
      exports.beforePrompt = function(payload) {
        var lv = level();
        if (lv === '关') return null;
        var msgs = (payload && payload.recentMessages) || [];
        var text = msgs.map(function(m){ return String(m.content || ''); }).join('\n');
        var hits = detect(text);
        var lines = ['【叙事阻尼器 · ' + lv + '】', LEVELS[lv]];
        if (hits.length) lines.push('最近文本出现了这些套路表达：' + hits.slice(0, 8).join('、') + '。本轮请换用更具体的动作、细节或留白，不要重复它们。');
        lines.push('句式要求：避免连续使用相同的句首与比喻，每段至少有一处具体可感的动作或环境细节。');
        return { injections: [{ title: '叙事阻尼器', content: lines.join('\n'), priority: 62, position: 'system', role: 'system', maxTokens: 260 }] };
      };
      exports.afterReply = function(payload) {
        if (level() === '关') return null;
        var text = String((payload && payload.text) || '');
        if (!text) return null;
        var hits = detect(text);
        if (hits.length) pushHit(new Date().toISOString().slice(11, 19) + ' ' + hits.slice(0, 5).join('、'));
        return null;
      };
      exports.actions = {
        refresh: function(state) {
          var lv = level();
          return { state: { level: lv, extra: Atelier.storage.get('extra', '') || '' }, fields: { preview: preview(lv) } };
        },
        save: function(state) {
          var lv = LEVELS[state.level] ? state.level : '中';
          Atelier.storage.set('level', lv);
          Atelier.storage.set('extra', String(state.extra || ''));
          return { state: { level: lv, extra: String(state.extra || '') }, fields: { preview: preview(lv) }, toast: '已保存叙事阻尼器设置（' + lv + '）' };
        }
      };
    })();
    """#

    private static let compassJS = #"""
    (function(){
      exports.panel = {
        title: '剧情罗盘',
        icon: 'safari',
        description: '多路线剧情罗盘：明线直接注入方向；暗线作为盲盒隐藏，揭晓前只提示「有暗线在酝酿」，可随机揭晓。',
        controls: [
          { type: 'textarea', id: 'newRoute', label: '新增路线（每行一条）', default: '' },
          { type: 'picker', id: 'kind', label: '路线类型', options: ['明线（可见）', '暗线（盲盒，揭晓前不注入内容）'], default: '明线（可见）' },
          { type: 'stepper', id: 'index', label: '路线序号（完成 / 揭晓 / 删除用）', min: 1, max: 50, step: 1, default: '1' }
        ],
        actions: [
          { id: 'addRoute', label: '添加路线', primary: true },
          { id: 'revealRoute', label: '揭晓 / 隐藏' },
          { id: 'blindReveal', label: '盲盒随机揭晓' },
          { id: 'completeRoute', label: '标记完成 / 恢复' },
          { id: 'removeRoute', label: '删除' },
          { id: 'clearDone', label: '清除已完成' }
        ],
        fields: [
          { id: 'routes', label: '路线列表', multiline: true }
        ]
      };
      function readRoutes() {
        var list = Atelier.storage.get('routes', null);
        if (!Array.isArray(list)) {
          // 从旧版 goals 迁移为明线
          var goals = Atelier.storage.get('goals', []);
          list = Array.isArray(goals) ? goals.map(function(g, i) {
            return { id: g.id || ('g' + i), title: String(g.text || ''), detail: '', kind: 'open', revealed: true, done: !!g.done };
          }) : [];
          Atelier.storage.set('routes', list);
        }
        return list.filter(function(r){ return r && typeof r.title === 'string'; });
      }
      function saveRoutes(list) { Atelier.storage.set('routes', list); }
      function render(list) {
        if (!list.length) return '还没有剧情路线。输入路线后点「添加路线」。';
        return list.map(function(r, i) {
          var head = (i + 1) + '. ' + (r.done ? '✓ ' : '○ ');
          if (r.kind === 'hidden' && !r.revealed) return head + '[暗线 · 盲盒未揭晓] ???';
          var tag = r.kind === 'hidden' ? '[暗线 · 已揭晓] ' : '[明线] ';
          return head + tag + r.title + (r.detail ? ' —— ' + r.detail : '');
        }).join('\n');
      }
      function idxOf(list, state) {
        return Math.max(1, Math.min(list.length || 1, Number(state.index) || 1)) - 1;
      }
      exports.beforePrompt = function(payload) {
        var list = readRoutes();
        var active = list.filter(function(r){ return !r.done; });
        if (!active.length) return null;
        var visible = active.filter(function(r){ return r.kind !== 'hidden' || r.revealed; });
        var hiddenCount = active.filter(function(r){ return r.kind === 'hidden' && !r.revealed; }).length;
        var lines = [];
        if (visible.length) {
          lines.push('【剧情罗盘 · 进行中的剧情方向】');
          visible.slice(0, 8).forEach(function(r, i) {
            lines.push((i + 1) + '. ' + (r.kind === 'hidden' ? '（暗线已揭晓）' : '') + r.title + (r.detail ? '：' + r.detail : ''));
          });
          lines.push('请让故事自然朝这些方向推进，不要直接复述清单，也不要强行在一轮内全部收束。');
        }
        if (hiddenCount > 0) {
          if (lines.length) lines.push('');
          lines.push('【暗线提示】还有 ' + hiddenCount + ' 条未揭晓的暗线正在后台发展。本轮可以自然埋下 1 个与它们呼应的细节或伏笔，但不要直接揭示其内容。');
        }
        if (!lines.length) return null;
        return { injections: [{ title: '剧情罗盘', content: lines.join('\n'), priority: 72, position: 'system', role: 'system', maxTokens: 320 }] };
      };
      exports.actions = {
        refresh: function(state) { return { state: state, fields: { routes: render(readRoutes()) } }; },
        addRoute: function(state) {
          var lines = String(state.newRoute || '').split('\n').map(function(s){ return s.trim(); }).filter(Boolean);
          if (!lines.length) return { state: state, fields: { routes: render(readRoutes()) }, toast: '请先填写新路线' };
          var list = readRoutes();
          var hidden = state.kind && String(state.kind).indexOf('暗线') === 0;
          lines.slice(0, 8).forEach(function(line, i) {
            if (list.length >= 50) return;
            var title = line, detail = '';
            var parts = line.split(/[：:]|——/);
            if (parts.length > 1 && parts[0].trim().length <= 24) { title = parts.shift().trim(); detail = parts.join('：').trim(); }
            list.push({ id: 'r' + Date.now() + '_' + (list.length + i), title: title.slice(0, 80), detail: detail.slice(0, 160), kind: hidden ? 'hidden' : 'open', revealed: !hidden, done: false });
          });
          saveRoutes(list);
          state.newRoute = '';
          return { state: state, fields: { routes: render(list) }, toast: '已添加 ' + Math.min(lines.length, 8) + ' 条' + (hidden ? '暗线' : '明线') };
        },
        revealRoute: function(state) {
          var list = readRoutes(); var i = idxOf(list, state);
          if (list[i]) {
            if (list[i].kind === 'hidden') {
              list[i].revealed = !list[i].revealed; saveRoutes(list);
              return { state: state, fields: { routes: render(list) }, toast: list[i].revealed ? '已揭晓暗线：' + list[i].title.slice(0, 20) : '已重新隐藏为盲盒' };
            }
            return { state: state, fields: { routes: render(list) }, toast: '明线无需揭晓' };
          }
          return { state: state, fields: { routes: render(list) }, toast: '没有对应序号的路线' };
        },
        blindReveal: function(state) {
          var list = readRoutes();
          var candidates = [];
          list.forEach(function(r, i){ if (r.kind === 'hidden' && !r.revealed && !r.done) candidates.push(i); });
          if (!candidates.length) return { state: state, fields: { routes: render(list) }, toast: '没有未揭晓的暗线' };
          var pick = candidates[(Math.max(1, Atelier.randomInt(candidates.length)) - 1) % candidates.length];
          list[pick].revealed = true; saveRoutes(list);
          return { state: state, fields: { routes: render(list) }, toast: '盲盒揭晓第 ' + (pick + 1) + ' 条：' + list[pick].title.slice(0, 24) };
        },
        completeRoute: function(state) {
          var list = readRoutes(); var i = idxOf(list, state);
          if (list[i]) { list[i].done = !list[i].done; saveRoutes(list); }
          return { state: state, fields: { routes: render(list) }, toast: list[i] ? (list[i].done ? '已标记完成：第 ' + (i + 1) + ' 条' : '已恢复为进行中：第 ' + (i + 1) + ' 条') : '没有对应序号的路线' };
        },
        removeRoute: function(state) {
          var list = readRoutes(); var i = idxOf(list, state);
          if (list[i]) { var removed = list.splice(i, 1)[0]; saveRoutes(list); return { state: state, fields: { routes: render(list) }, toast: '已删除：' + removed.title.slice(0, 24) }; }
          return { state: state, fields: { routes: render(list) }, toast: '没有对应序号的路线' };
        },
        clearDone: function(state) {
          var list = readRoutes(); var kept = list.filter(function(r){ return !r.done; });
          saveRoutes(kept);
          return { state: state, fields: { routes: render(kept) }, toast: '已清除 ' + (list.length - kept.length) + ' 条已完成路线' };
        }
      };
    })();
    """#

    private static let memoryBookJS = #"""
    (function(){
      exports.panel = {
        title: '记忆簿',
        icon: 'book.closed.fill',
        description: '查看当前会话的剧情摘要与长期事实记忆，也可手动补充一条事实；需要 readLibrary + writeData 权限。',
        controls: [
          { type: 'text', id: 'fact', label: '新增事实（如：配角林墨是左撇子）', default: '' }
        ],
        actions: [
          { id: 'refresh', label: '刷新记忆簿', primary: true },
          { id: 'add', label: '记下这条事实' }
        ],
        fields: [
          { id: 'summary', label: '剧情摘要', multiline: true },
          { id: 'facts', label: '长期事实', multiline: true }
        ]
      };
      function load(cb) {
        var r = Atelier.host('memory.list', {});
        if (!r || r.error || r.ok === false) {
          return { summary: '读取失败：' + ((r && r.error) || '宿主未返回结果'), facts: '—' };
        }
        var summary = String(r.summary || '').trim();
        var items = r.items || [];
        var lines = [];
        for (var i = 0; i < items.length; i++) {
          lines.push((i + 1) + '. ' + String(items[i].content || ''));
        }
        return { summary: summary || '（还没有剧情摘要，可在侧栏「记忆」中总结）', facts: lines.length ? lines.join('\n') : '（还没有长期事实）' };
      }
      exports.actions = {
        refresh: function(state) {
          var d = load();
          return { state: state, fields: { summary: d.summary, facts: d.facts }, toast: '记忆簿已刷新' };
        },
        add: function(state) {
          var text = String(state.fact || '').trim();
          if (!text) return { state: state, fields: {}, toast: '请先填写要记下的事实' };
          var r = Atelier.host('memory.add', { text: text });
          if (!r || r.error || r.ok === false) {
            return { state: state, fields: {}, toast: '写入失败：' + ((r && r.error) || '未知错误') };
          }
          state.fact = '';
          var d = load();
          return { state: state, fields: { summary: d.summary, facts: d.facts }, toast: '已写入记忆簿' };
        }
      };
    })();
    """#

    private static let achievementsJS = #"""
    (function(){
      exports.panel = {
        title: '成就',
        icon: 'trophy.fill',
        description: '每次回复完成后自动统计轮数与字数，解锁本地成就；不联网、不改正文。',
        controls: [],
        actions: [
          { id: 'refresh', label: '刷新成就', primary: true },
          { id: 'reset', label: '重置统计' }
        ],
        fields: [
          { id: 'stats', label: '当前统计' },
          { id: 'badges', label: '已解锁成就', multiline: true }
        ]
      };
      function stats() {
        var s = Atelier.storage.get('stats', null);
        if (!s || typeof s !== 'object') s = { replies: 0, chars: 0, dialogues: 0 };
        s.replies = Number(s.replies) || 0;
        s.chars = Number(s.chars) || 0;
        s.dialogues = Number(s.dialogues) || 0;
        return s;
      }
      function save(s) { Atelier.storage.set('stats', s); }
      var DEFS = [
        { id: 'first', name: '初试锋芒', need: 1, get: function(s){ return s.replies; }, unit: '轮回复' },
        { id: 'ten', name: '十轮回响', need: 10, get: function(s){ return s.replies; }, unit: '轮回复' },
        { id: 'fifty', name: '半百篇章', need: 50, get: function(s){ return s.replies; }, unit: '轮回复' },
        { id: 'tenk', name: '万字长卷', need: 10000, get: function(s){ return s.chars; }, unit: '字' },
        { id: 'voice', name: '对白百句', need: 100, get: function(s){ return s.dialogues; }, unit: '句对白' }
      ];
      function render(s) {
        var lines = [];
        for (var i = 0; i < DEFS.length; i++) {
          var d = DEFS[i]; var cur = Math.min(d.need, d.get(s));
          var ok = d.get(s) >= d.need;
          lines.push((ok ? '🏆 ' : '○ ') + d.name + '（' + cur + '/' + d.need + ' ' + d.unit + '）');
        }
        return lines.join('\n');
      }
      exports.afterReply = function(payload) {
        var text = String((payload && payload.text) || '');
        var s = stats();
        s.replies += 1;
        s.chars += text.length;
        var m = text.match(/[“”「」『』"]/g);
        s.dialogues += m ? Math.floor(m.length / 2) : 0;
        save(s);
        return { text: text };
      };
      exports.actions = {
        refresh: function(state) {
          var s = stats();
          return { state: state, fields: { stats: '回复 ' + s.replies + ' 轮 · 累计 ' + s.chars + ' 字 · 对白约 ' + s.dialogues + ' 句', badges: render(s) }, toast: '成就已刷新' };
        },
        reset: function(state) {
          var s = { replies: 0, chars: 0, dialogues: 0 };
          save(s);
          return { state: state, fields: { stats: '回复 0 轮 · 累计 0 字 · 对白约 0 句', badges: render(s) }, toast: '统计已重置' };
        }
      };
    })();
    """#
}