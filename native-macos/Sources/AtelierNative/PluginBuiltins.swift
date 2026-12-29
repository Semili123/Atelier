import Foundation

/// 随酒馆分发的内置插件：清单与入口脚本在首次启动时写入 `data/plugins/<id>/`。
/// 内置插件和第三方插件走同一套 JSContext 宿主、权限沙盒与声明式面板。
enum PluginBuiltins {
    struct Builtin {
        let manifest: PluginManifest
        let js: String
    }

    static var all: [Builtin] {
        var dice = PluginManifest(id: "dsh-dice", name: "命运之骰", version: "1.0.0")
        dice.builtin = true
        dice.author = "Atelier"
        dice.icon = "die.face.5"
        dice.group = "插件"
        dice.detail = "CSPRNG 掷骰与 d100 检定，记录最近 12 次掷骰历史。"
        dice.permissions = PluginPermissions(network: [], storage: true, readLibrary: false, writeData: false, promptInject: false, modelCall: false)

        var damper = PluginManifest(id: "narrative-damper", name: "叙事阻尼器", version: "1.0.0")
        damper.builtin = true
        damper.author = "Atelier"
        damper.icon = "dial.medium"
        damper.group = "插件"
        damper.detail = "检测最近文本里的套路化表达，并在每轮提示词中注入叙事约束。"
        damper.permissions = PluginPermissions(network: [], storage: true, readLibrary: true, writeData: false, promptInject: true, modelCall: false)

        var compass = PluginManifest(id: "story-compass", name: "剧情罗盘", version: "1.0.0")
        compass.builtin = true
        compass.author = "Atelier"
        compass.icon = "safari"
        compass.group = "插件"
        compass.detail = "维护进行中的剧情目标，并作为方向指引注入每轮提示词。"
        compass.permissions = PluginPermissions(network: [], storage: true, readLibrary: true, writeData: false, promptInject: true, modelCall: false)

        return [
            Builtin(manifest: dice, js: diceJS),
            Builtin(manifest: damper, js: damperJS),
            Builtin(manifest: compass, js: compassJS)
        ]
    }

    private static let diceJS = #"""
    (function(){
      exports.panel = {
        title: '命运之骰',
        icon: 'die.face.5',
        description: '使用系统安全随机数的掷骰与 d100 检定；结果同时写入本地历史。',
        controls: [
          { type: 'picker', id: 'sides', label: '骰子面数', options: ['4','6','8','10','12','20','100'], default: '20' },
          { type: 'stepper', id: 'count', label: '骰子数量', min: 1, max: 8, step: 1, default: '1' },
          { type: 'stepper', id: 'modifier', label: '修正值', min: -20, max: 20, step: 1, default: '0' },
          { type: 'picker', id: 'mode', label: '掷骰模式', options: ['普通掷骰', 'd100 检定'], default: '普通掷骰' },
          { type: 'stepper', id: 'target', label: '检定目标值（d100）', min: 1, max: 99, step: 1, default: '60' }
        ],
        actions: [
          { id: 'refresh', label: '刷新记录' },
          { id: 'roll', label: '掷骰', primary: true }
        ],
        fields: [
          { id: 'result', label: '结果' },
          { id: 'detail', label: '明细与记录', multiline: true }
        ]
      };
      function history() { var h = Atelier.storage.get('history', []); return Array.isArray(h) ? h : []; }
      function pushHistory(line) { var h = history(); h.unshift(line); if (h.length > 12) h = h.slice(0, 12); Atelier.storage.set('history', h); }
      exports.actions = {
        refresh: function(state) {
          var h = history();
          return { state: state, fields: { result: state.lastResult || '—', detail: h.length ? h.join('\n') : '还没有掷骰记录。' } };
        },
        roll: function(state) {
          var sides = Math.max(2, Math.min(1000, Number(state.sides) || 20));
          var mod = Math.max(-100, Math.min(100, Number(state.modifier) || 0));
          var mode = state.mode || '普通掷骰';
          var resultText, detail;
          if (mode === 'd100 检定') {
            var roll = Atelier.randomInt(100);
            var target = Math.max(1, Math.min(99, Number(state.target) || 60)) + mod;
            var outcome = roll === 1 ? '大成功' : (roll >= 96 ? '大失败' : (roll <= target ? '成功' : '失败'));
            resultText = outcome + '（d100=' + roll + '，目标 ' + (Number(state.target) || 60) + '）';
            detail = 'd100 检定：掷出 ' + roll + '，修正 ' + mod + ' → 有效目标 ' + target + ' → ' + outcome;
          } else {
            var count = Math.max(1, Math.min(8, Number(state.count) || 1));
            var rolls = [], sum = 0;
            for (var i = 0; i < count; i++) { var v = Atelier.randomInt(sides); rolls.push(v); sum += v; }
            var total = sum + mod;
            resultText = String(total);
            detail = count + 'd' + sides + '：[' + rolls.join(', ') + ']' + (mod !== 0 ? (mod > 0 ? ' + ' + mod : ' - ' + Math.abs(mod)) : '') + ' = ' + total;
          }
          state.lastResult = resultText;
          pushHistory(new Date().toISOString().slice(11, 19) + ' ' + detail);
          return { state: state, fields: { result: resultText, detail: history().join('\n') }, toast: detail };
        }
      };
    })();
    """#

    private static let damperJS = #"""
    (function(){
      exports.panel = {
        title: '叙事阻尼器',
        icon: 'dial.medium',
        description: '检测最近文本中的套路化表达，并在下一轮提示词中注入叙事约束。',
        controls: [
          { type: 'picker', id: 'level', label: '阻尼强度', options: ['关','轻','中','强'], default: '中' },
          { type: 'textarea', id: 'extra', label: '自定义禁用表达（每行一条）', default: '' }
        ],
        actions: [
          { id: 'refresh', label: '刷新' },
          { id: 'save', label: '保存设置', primary: true }
        ],
        fields: [
          { id: 'preview', label: '当前生效强度', multiline: true }
        ]
      };
      var LEVELS = {
        '轻': '轻度：保持句式多样，避免重复的拟声与情绪套句。',
        '中': '中度：禁止用「嘴角微微上扬」「眼中闪过一丝」「不由自主」「仿佛时间静止」等套话堆砌情绪，用具体动作与场景细节表达。',
        '强': '强度：严格节制形容与情绪直接陈述，禁止套路化比喻，优先动作、环境细节与留白。'
      };
      var CLICHES = [
        { re: /嘴角.{0,4}(微微|轻轻)?上扬|勾起.{0,3}弧度/, tip: '「嘴角上扬 / 勾起弧度」' },
        { re: /眼中闪过|眼眸里闪过|眼底闪过/, tip: '「眼中闪过」' },
        { re: /不由自主|情不自禁/, tip: '「不由自主 / 情不自禁」' },
        { re: /仿佛时间(都)?静止|时间仿佛/, tip: '「时间静止」' },
        { re: /空气(仿佛|似乎|一下子)?凝固/, tip: '「空气凝固」' },
        { re: /深吸了?一口气/, tip: '「深吸一口气」' },
        { re: /一丝.{0,4}(不易察觉的)?(笑意|尴尬|慌乱)/, tip: '「一丝…」' }
      ];
      function level() { var v = Atelier.storage.get('level', '中'); return LEVELS[v] ? v : '中'; }
      function extraLines() { var v = Atelier.storage.get('extra', ''); return String(v || '').split('\n').map(function(s){ return s.trim(); }).filter(Boolean); }
      function escaped(line) { return line.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }
      function preview(lv) {
        if (lv === '关') return '已关闭：不会注入任何约束。';
        return '当前强度：' + lv + '\n' + LEVELS[lv] + (extraLines().length ? '\n自定义禁用：' + extraLines().join('、') : '');
      }
      exports.beforePrompt = function(payload) {
        var lv = level();
        if (lv === '关') return null;
        var msgs = (payload && payload.recentMessages) || [];
        var text = msgs.map(function(m){ return String(m.content || ''); }).join('\n');
        var hits = [];
        CLICHES.forEach(function(c){ if (c.re.test(text)) hits.push(c.tip); });
        extraLines().forEach(function(line){ if (line && text.indexOf(line) >= 0) hits.push('「' + line + '」'); });
        var lines = ['【叙事阻尼器 · ' + lv + '】', LEVELS[lv]];
        if (hits.length) lines.push('最近文本出现了这些套路表达：' + hits.slice(0, 6).join('、') + '。本轮请换用更具体的动作、细节或留白，不要重复它们。');
        return { injections: [{ title: '叙事阻尼器', content: lines.join('\n'), priority: 62, position: 'system', role: 'system', maxTokens: 240 }] };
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
        description: '维护进行中的剧情目标，并作为方向指引注入每轮提示词。',
        controls: [
          { type: 'textarea', id: 'newGoal', label: '新增目标（每行一条）', default: '' },
          { type: 'stepper', id: 'index', label: '目标序号（标记完成 / 删除用）', min: 1, max: 50, step: 1, default: '1' }
        ],
        actions: [
          { id: 'addGoal', label: '添加目标', primary: true },
          { id: 'completeGoal', label: '标记完成 / 恢复' },
          { id: 'removeGoal', label: '删除' },
          { id: 'clearDone', label: '清除已完成' }
        ],
        fields: [
          { id: 'goals', label: '目标列表', multiline: true }
        ]
      };
      function goals() {
        var g = Atelier.storage.get('goals', []);
        return Array.isArray(g) ? g.filter(function(x){ return x && typeof x.text === 'string'; }) : [];
      }
      function saveGoals(list) { Atelier.storage.set('goals', list); }
      function render(list) {
        if (!list.length) return '还没有剧情目标。输入目标后点「添加目标」。';
        return list.map(function(g, i){ return (i + 1) + '. ' + (g.done ? '✓ ' : '○ ') + g.text; }).join('\n');
      }
      exports.beforePrompt = function(payload) {
        var active = goals().filter(function(g){ return !g.done; });
        if (!active.length) return null;
        var lines = active.slice(0, 8).map(function(g, i){ return (i + 1) + '. ' + g.text; });
        return { injections: [{ title: '剧情罗盘', content: '【剧情罗盘 · 进行中的剧情方向】\n' + lines.join('\n') + '\n请让故事自然朝这些方向推进，不要直接复述目标清单，也不要强行在一轮内全部收束。', priority: 70, position: 'system', role: 'system', maxTokens: 260 }] };
      };
      exports.actions = {
        refresh: function(state) { return { state: state, fields: { goals: render(goals()) } }; },
        addGoal: function(state) {
          var lines = String(state.newGoal || '').split('\n').map(function(s){ return s.trim(); }).filter(Boolean);
          if (!lines.length) return { state: state, fields: { goals: render(goals()) }, toast: '请先填写新目标' };
          var list = goals();
          lines.slice(0, 10).forEach(function(line){ if (list.length < 50) list.push({ id: 'g' + Date.now() + '_' + list.length, text: line.slice(0, 120), done: false }); });
          saveGoals(list);
          state.newGoal = '';
          return { state: state, fields: { goals: render(list) }, toast: '已添加 ' + Math.min(lines.length, 10) + ' 条剧情目标' };
        },
        completeGoal: function(state) {
          var list = goals();
          var idx = Math.max(1, Math.min(list.length || 1, Number(state.index) || 1)) - 1;
          if (list[idx]) { list[idx].done = !list[idx].done; saveGoals(list); }
          return { state: state, fields: { goals: render(list) }, toast: list[idx] ? (list[idx].done ? '已标记完成：第 ' + (idx + 1) + ' 条' : '已恢复为进行中：第 ' + (idx + 1) + ' 条') : '没有对应序号的目标' };
        },
        removeGoal: function(state) {
          var list = goals();
          var idx = Math.max(1, Math.min(list.length || 1, Number(state.index) || 1)) - 1;
          if (list[idx]) {
            var removed = list.splice(idx, 1)[0];
            saveGoals(list);
            return { state: state, fields: { goals: render(list) }, toast: '已删除：' + removed.text.slice(0, 24) };
          }
          return { state: state, fields: { goals: render(list) }, toast: '没有对应序号的目标' };
        },
        clearDone: function(state) {
          var list = goals();
          var kept = list.filter(function(g){ return !g.done; });
          saveGoals(kept);
          return { state: state, fields: { goals: render(kept) }, toast: '已清除 ' + (list.length - kept.length) + ' 条已完成目标' };
        }
      };
    })();
    """#
}