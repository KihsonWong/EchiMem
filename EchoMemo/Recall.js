// Runs unmodified in JavaScriptCore and Node. Return indices, never invented answers.
// All timestamps are Unix milliseconds. Use local calendar days, including across DST.
function recall(question, notes, now) {
    return recallPlan(question, notes, now).indices;
}

// Recognize stock questions, keeping the place separate from the item category.
// Only broaden a category question, never a request for a specific item or a preference.
function foodQuery(subject) {
    const query = subject.replace(/^(?:请问|请|帮我|查一下|看看|我想知道|现在|我家|在)+/, '')
        .replace(/[吗呢呀啊了？]+$/, '');
    const placePattern = /在?(厨房|冰箱|冷冻室|冷藏室|橱柜|储藏室|储物柜|食品柜|零食柜|餐桌|背包|家里)(?:里面?|中|上面?)?/;
    const place = query.match(placePattern);
    if (!place) return null;
    const category = query.replace(placePattern, '')
        .replace(/^(?:还有没有|有没有|还|都|有|剩下|剩|放着|放了|什么|些|哪些|啥|点|能|可以|好|可|了|的)+/, '')
        .replace(/^([吃喝])(?:点|些)?(?:什么|啥|哪些)$/, '$1')
        .replace(/的东西$|的$/, '');
    const groups = {
        水果: /水果|苹果|香蕉|橙子|橘子|桔子|葡萄|草莓|西瓜|芒果|蓝莓|猕猴桃|火龙果|榴莲|雪梨|桃子|柚子/,
        零食: /零食|小吃|点心|饼干|薯片|坚果|花生|瓜子|巧克力|糖果|果冻|蛋糕|冰淇淋|雪糕|辣条|牛肉干/,
        饮料: /喝的|饮料|饮品|牛奶|酸奶|豆浆|可乐|雪碧|果汁|汽水|矿泉水|苏打水|咖啡|奶茶|绿茶|红茶|啤酒/,
        主食: /主食|方便面|泡面|速食面|挂面|面条|意面|拉面|螺[蛳丝]粉|米粉|米线|大米|米饭|面粉|馒头|包子|饺子|水饺|馄饨|汤圆|面包|吐司|燕麦|披萨|三明治/,
        蔬菜: /蔬菜|青菜|白菜|菠菜|生菜|西红柿|番茄|土豆|黄瓜|胡萝卜|西兰花|洋葱|蘑菇|茄子|豆角|玉米/
    };
    const food = /吃的|食物|食品|食材|鸡蛋|鸭蛋|豆腐|火腿|香肠|鸡肉|鸡翅|鸡腿|牛肉|猪肉|羊肉|排骨|鱼肉|虾仁|罐头/;
    const all = /^(?:吃|食物|食品|食材)$/.test(category);
    const group = /^(?:喝|饮品)$/.test(category) ? groups.饮料 : groups[category];
    if (!all && !(group instanceof RegExp)) return null;
    const solids = [food, groups.主食, groups.水果, groups.零食, groups.蔬菜];
    return {
        place: place[1],
        classify(text) {
            // Remove compound names for appliances and containers before classifying.
            const items = text.replace(/(?:食品|食物|水果|零食|饮料|蔬菜|食材|面包|豆浆|咖啡|方便面|泡面|牛奶|苹果)(?:机|刀|盒|袋|柜|碗|杯|瓶|盘|篮|手机|电脑|充电器)/g, '');
            const edible = solids.some(pattern => pattern.test(items));
            if (all ? edible : group.test(items)) return 'match';
            // A different category or a kitchen appliance is not a useful fallback.
            if (edible || groups.饮料.test(items) || items !== text) return 'skip';
            return /[一二两三四五六七八九十几\d][袋盒罐包瓶份斤颗枚块提排听根片把双套台盘碗克筒串捆]|食材/.test(items) ? 'candidate' : 'skip';
        }
    };
}

// The native app may run a local language model on the filtered candidates when
// no rule matches. Dates, personal identifiers and sensitive fields stay strict.
function recallPlan(question, notes, now) {
    const empty = { indices: [], candidates: [] };
    const offsets = {前天: -2, 昨天: -1, 今天: 0, 明天: 1, 后天: 2};
    const datePattern = /前天|昨天|今天|明天|后天|(?:(\d{4})年)?(\d{1,2})月(\d{1,2})[日号]/g;
    const periods = {早上: [6, 12], 上午: [6, 12], 中午: [11, 14], 下午: [12, 18], 晚上: [18, 24]};
    const periodPattern = /早上|上午|中午|下午|晚上/;
    function day(time, offset = 0) {
        const d = new Date(time);
        return new Date(d.getFullYear(), d.getMonth(), d.getDate() + offset).getTime();
    }
    function dates(text, time, defaultYear) {
        return Array.from(text.matchAll(datePattern), ([word, year, month, date]) => {
            if (!month) return day(time, offsets[word]);
            const d = new Date(year ? +year : defaultYear, +month - 1, +date);
            return d.getMonth() + 1 === +month && d.getDate() === +date ? d.getTime() : NaN;
        });
    }
    const aliases = [
        [/妈妈|母亲|老妈|妈(?=的)/g, '妈妈'], [/爸爸|父亲|老爸|爸(?=的)/g, '爸爸'],
        [/太太|妻子|媳妇/g, '老婆'], [/丈夫/g, '老公'], [/生辰|出生日期|诞辰/g, '生日'],
        [/驾驶证/g, '驾照'], [/社会保障卡/g, '社保卡'], [/医疗保险卡/g, '医保卡'],
        [/(?:出国|出境)(?:时)?(?:要)?用的?证件/g, '护照'], [/充电宝|移动电源/g, '充电宝'],
        [/手机号码?|电话号码?|联络方式|联系方式|联系电话/g, '电话'],
        [/电子邮件地址|电子邮箱|邮箱地址|电子邮件|email/g, '邮箱'],
        [/取快递的?(?:验证码|密码|码)|快递取件码|快递码|取货码/g, '取件码'],
        [/口令/g, '密码'], [/最爱吃|爱吃/g, '喜欢吃'], [/无线网(?:络)?/g, 'wifi'],
        [/开(?:个|一次)?会|碰头会?|那场会(?!议)|评审会(?!议)/g, m => m.startsWith('评审') ? '评审会议' : '会议'],
        [/停的车/g, '车停'], [/汽车|轿车|车子|车辆/g, '车'], [/停车位|车位|停车(?!场)/g, '车停'],
        [/存放|搁|塞|收好|藏好|收(?=在|哪|到|起来)/g, '放'],
        [/看牙医?|牙医|牙科|口腔医院/g, '看牙'], [/检查身体|身体检查/g, '体检'],
        [/复诊/g, '复查'], [/快递包裹|包裹/g, '快递'],
        [/遥控板/g, '遥控器'], [/飞机(?=几点|什么时候|起飞|票)/g, '航班'],
        [/打预防针|接种疫苗/g, '打疫苗'], [/吃(?:晚|午|早)饭/g, '吃饭'],
        [/借了?我|向我借了?|欠我/g, '欠我'], [/双肩包/g, '背包'], [/装宽带的?师傅/g, '宽带师傅']
    ];
    function clean(text) {
        let value = text.normalize('NFKC').toLowerCase()
            .replace(/[\s\p{P}\p{S}]/gu, '')
            .replace(/([昨今明])([早晚])上?/g, '$1天$2上')
            .replace(/星期|礼拜/g, '周').replace(/周天/g, '周日')
            .replace(/我妈(?!妈)/g, '妈妈').replace(/我爸(?!爸)/g, '爸爸');
        for (const [pattern, replacement] of aliases) value = value.replace(pattern, replacement);
        return value;
    }
    const q = clean(question);
    if (!q) return empty;
    // Resolve reporting periods against local midnights, not a rolling 24h.
    const report = q.match(/^(?:请|帮我|给我|我想|我|麻烦你)*(总结|概括|汇总|回顾|整理)(?:一下|下)?(.*)$/);
    if (report) {
        const range = report[2].match(/最近一周|最近七天|最近7天|过去一周|近七天|近7天|这周|本周|前天|昨天|今天|最近/);
        const period = range?.[0] || '';
        const start = period in offsets ? day(now, offsets[period]) : /本周|这周/.test(period) ?
            day(now, -((new Date(now).getDay()+6)%7)) : period ? day(now,-6) : -Infinity;
        const end = period in offsets ? day(now, offsets[period]+1) : day(now,1);
        const topic = report[2].replace(period, '').replace(/我|记了什么|记录|记忆|记下|记过|内容|的|事项|事情|关于|所有|全部/g, '');
        const indices = notes.map((_,i) => i).filter(i => {
            const row = notes[i];
            return row.time >= start && row.time < end && (!topic || clean(row.text).includes(topic) || memoryCategory(row.text) === topic);
        }).sort((a,b) => notes[b].time - notes[a].time);
        if (!indices.length) return empty;
        const counts = new Map();
        for (const i of indices) {
            const label = memoryCategory(notes[i].text);
            counts.set(label,(counts.get(label) || 0)+1);
        }
        const stats = Array.from(counts, ([name,n]) => `${name}${n}条`).join('、');
        const excerpts = indices.slice(0,3).map(i => notes[i].text.slice(0,100)).join('；');
        return {indices, candidates:[], summary:`共${indices.length}条，${stats}。${indices.length > 3 ? '最近三条，' : ''}${excerpts}`};
    }
    if (/^(?:请|帮我|看看|查看|查一下|我的|我|还有|现在)*(?:购物清单(?:里|上)?(?:有|还|都|什么|哪些|要买|东西|没买|待买|待购|呢|吗|啥)*|还?要买(?:什么|啥|哪些东西)|还有什么没买|待购清单)$/.test(q)) {
        const indices = notes.flatMap((row,i) => row.text.startsWith('待购：') ? [i] : []);
        const titles = indices.slice(0,10).map(i => notes[i].text.slice(3));
        return {indices, candidates:[], summary:indices.length ? `待购${indices.length}项，` + titles.join('、') + (indices.length > 10 ? '等。' : '。') : '购物清单里没有待购项。'};
    }
    const meal = mealOverview(q, notes);
    if (meal) return meal;
    const stock = quantityAnswer(question, notes);
    if (stock) return stock;
    const target = dates(q, now, new Date(now).getFullYear())[0];
    const dated = target !== undefined;
    const period = q.match(periodPattern)?.[0];
    const aboutRecording = /记下|记过|记了|记的|记录|说过|说了|说的|告诉过/.test(q);
    const subject = q.replace(datePattern, '').replace(periodPattern, '');
    const inventory = foodQuery(subject);
    const overview = /^(请|帮我|我|你|都|还|最近|刚才|刚刚|上次|最后一条|之前|的|是|给我|看看|回顾|有|需要|要|做|记住|记下|记过|记得|记录|记|说过|说|了|些|什么|哪些|啥|内容|事情|事儿|事|办|安排|计划|吗|呢|啊)+$/.test(subject);
    const list = overview && (dated || /最近|最后一条|刚才|刚刚|上次|记|说/.test(q));
    const latest = list && /刚才|刚刚|上次|最后一条/.test(q);
    const particles = /[我你的把被给了过是在到着将]/g;
    let key = subject
        .replace(/我们|帮我看看|帮我查查|找谁|约的|这个(?=周)|那个(?=周)|(?:在哪儿?|去哪儿?)拿$/g, '')
        .replace(/(?:我)?(?:有点)?想不起来了?|我忘了|我想知道|能不能|能否|麻烦你?|可不可以|可以/g, '')
        .replace(/帮我(?:找找?|想想?|回想|回忆)|我想找|找不到了?|能找到|跑哪儿?去|在什么地方|放到哪儿?去/g, '')
        .replace(/下次|是啥时候|啥时候|定在|约在|安排在|那[场把张条]|的事$|约了谁|哪一个地方|的东西|了不$/g, '')
        .replace(/得买点/g, '买').replace(/约我干嘛/g, '').replace(/嘛$/, '').replace(/的会(?=什么|几|哪|$)/g, '会议')
        .replace(/怎么联[系络]|如何联[系络]/g, '电话').replace(/(?:怎么|如何)连(接)?/g, '')
        .replace(/几号车停|车停车停/g, '车停').replace(/欠我多少钱/g, '欠我')
        .replace(/多少(?:块)?钱|多长时间|几时|哪个地方|几层|哪层|几点钟?/g, '')
        .replace(/(?:会议|开会)时间/g, '会议').replace(/预约|起飞(?=了?$)/g, '')
        .replace(/(跟|和|与)(?=[小老][\u4e00-\u9fff])/g, '')
        .replace(/请问|请|帮我|给我|告诉我|提醒我|查一查|查一下|找一下|想问一下|知道|记不记得|还记得|记得|记下|记录|记过|记的|说过|说的|上次|刚才|之前|最近|后来|到底|现在|有没有|那个/g, '')
        .replace(/什么时候|什么地方|什么位置|什么时间|哪一天|哪一层|哪一[个次]|哪里|哪儿|哪天|几月|几号|几点钟?|几分|几时|多少|多久|什么|怎么|哪些|哪|谁|啥|吗|呢|呀|啊|来着|一下/g, '')
        .replace(particles, '').replace(/^(?:需要|要)?[和跟与]/, '')
        .replace(/(放置|放进|放入|放|位于|位置|开始|有|叫|时间|日期|安排|要|做|还|都|事)+$/, '');
    if (dated && /^(要)?去$/.test(key)) key = '去';
    else key = key.replace(/放?去$/, '');
    if (key === '车' && /哪|位置/.test(q)) key = '车停';
    if (!list && !key) return empty;
    key = key.replace(/去(?=看牙|体检|开会|会议|吃饭|医院)/g, '')
        .replace(/^有?需要(?=买|去)/, '').replace(/^要(?=买|去)/, '');
    // Keep known names, weekdays and numbers together, even in fuzzy queries.
    const anchors = key.match(/周[一二三四五六日]|[小老][赵钱孙李周吴郑王冯陈林张杨汤丁何胡刘马许高朱徐黄郭潘谢白金杜唐曾余邓罗卢蒋]|爸爸|妈妈|老婆|老公|[a-z]+\d*|\d+|身份证|门禁卡|驾照|社保卡|医保卡|银行卡|护照|钥匙扣|钥匙|生日|电话|邮箱|取件码|密码|号码|验证码/g) || [];
    const preference = key.includes('喜欢吃');
    const location = /哪|位置|找不到/.test(q);
    function eligible(text) {
        if (preference && /不喜欢吃/.test(key) !== /不喜欢吃/.test(text)) return false;
        if (location && q.includes('我的') && /(?:妈妈|爸爸|老婆|老公|儿子|女儿|哥哥|弟弟|姐姐|妹妹|小[王李张陈刘赵])的/.test(text) &&
            !/(?:妈妈|爸爸|老婆|老公|儿子|女儿|哥哥|弟弟|姐姐|妹妹|小[王李张陈刘赵])的/.test(q)) return false;
        if (location && key.endsWith('钥匙') && !text.replace(/钥匙扣/g, '').includes('钥匙')) return false;
        return anchors.every(term => /^\d+$/.test(term)
            ? (text.match(/\d+/g) || []).includes(term) : text.includes(term));
    }

    function matchesDay(note, text) {
        // “昨天记了什么” uses the save time. “今天有什么安排” uses the event day.
        if (aboutRecording) {
            if (dated && day(note.time) !== target) return false;
            if (!period) return true;
            const hour = new Date(note.time).getHours();
            const [from, to] = periods[period];
            return hour >= from && hour < to;
        }
        if (period && !text.includes(period) && !(['上午', '早上'].includes(period) && /上午|早上/.test(text))) return false;
        if (!dated) return true;
        if (Number.isNaN(target)) return false;
        const events = dates(text, note.eventBase ?? note.time, new Date(target).getFullYear());
        if (events.length) return events.includes(target);
        return !list && day(note.time) === target;
    }

    function score(text) {
        if (list) return 1;
        const content = text.replace(particles, '');
        if (content.includes(key)) return 1;
        // Match intact chunks in any order. Each piece must be present and
        // at least two characters long, including names we haven't seen before.
        if (key.length >= 4 && key.length <= 48) {
            const reachable = new Set([0]);
            for (const from of reachable) {
                for (let end = from + 2; end <= key.length; end++) {
                    if (!content.includes(key.slice(from, end))) break;
                    if (end === key.length) return 0.9;
                    reachable.add(end);
                }
            }
        }
        // Allow intervening words, e.g. “周五的项目评审会议” for “周五会议”.
        // Require every part, so “银行卡” cannot answer “医保卡”.
        if (key.length < 3 || key.length > 80) return 0;
        let start = 0, pairs = 0;
        for (let i = 0; i < key.length; i++) {
            const at = content.indexOf(key[i], start);
            if (at < 0) return 0;
            if (i && at === start) pairs++;
            start = at + 1;
        }
        return pairs >= Math.floor(key.length / 2) ? 0.85 : 0;
    }
    const hits = [], candidates = [];
    // Exclude common sensitive fields from semantic fallback.
    const allowRelated = !list && key.length >= 2 && key.length <= 80 &&
        !/密码|号码|电话|邮箱|验证码|取件码|身份证|生日|银行卡|钥匙扣|[0-9]|欠|借|不喜欢/.test(key);
    const sensitive = /密码|验证码|取件码|电话|邮箱|身份证|银行|卡号|账号|\d{5,}/;

    notes.forEach((note, index) => {
        const text = clean(note.text);
        if (!matchesDay(note, text) || !eligible(text)) return;
        if (inventory) {
            if (/^(待购|已购)：/.test(note.text)) return;
            if (!text.includes(inventory.place) || sensitive.test(text)) return;
            const kind = inventory.classify(text);
            if (kind === 'match') hits.push({index, relevance: 1, time: note.time});
            else if (allowRelated && kind === 'candidate') candidates.push(index);
            return;
        }
        const relevance = score(text);
        if (relevance) hits.push({index, relevance, time: note.time});
        else if (allowRelated && !sensitive.test(text)) {
            candidates.push(index);
        }
    });
    hits.sort((a, b) => b.relevance - a.relevance || b.time - a.time || a.index - b.index);
    const indices = (latest ? hits.slice(0, 1) : hits).map(hit => hit.index);
    if (inventory && indices.length) return {indices, candidates:[],summary:inventoryOverview(inventory, indices, notes)};
    return { indices, candidates: hits.length ? [] : candidates };
}

// One turn of the foreground conversation. The native side keeps the actual
// records, rechecks their identity and expires pending confirmations.
function conversationTurn(input, state, count, lastText = '', records = [], current = -1, focus = '', now = Date.now()) {
    const raw = input.trim();
    const key = raw.normalize('NFKC').replace(/[\s\p{P}]/gu, '');
    if (/^(结束对话|退出对话|停止对话|结束聊天|再见)$/.test(key)) return {kind:'end'};
    if (/^(取消|算了|不用了|不要删了?|不删了?|别删了?|取消删除|不确认|不要|停止)$/.test(key)) return {kind:'cancel'};
    // A reply during confirmation can only approve this exact pending record
    // or cancel. Never carry the approval forward to another operation.
    if (state === 'batch') return {kind:/^确认全部[。.!！]?$/.test(raw.replace(/\s/g, '')) ? 'commitBatch' : 'cancel'};
    if (state === 'confirm') return {kind:/^确认删除[。.!！]?$/.test(raw.replace(/\s/g, '')) ? 'remove' : 'cancel'};
    if (state === 'edit') return {kind:/^确认(?:修改|更新)[。.!！]?$/.test(raw.replace(/\s/g, '')) ? 'apply' : 'cancel'};
    if (state === 'create') return {kind:/^确认保存[。.!！]?$/.test(raw.replace(/\s/g, '')) ? 'create' : 'cancel'};
    if (!key || /^(确认全部|确认保存|确认修改|确认更新|删除|删掉|确认删除|确认|确定|是|好|好的|删除全部|全部删除|清空.*|删除所有.*)$/.test(key)) return {kind:'help'};
    const ordinal = key.match(/^(?:请|帮我)?(?:删除|删掉|删|选|选择)?第?([一二两三四五六七八九十]|\d+)(?:条|个)(?:记录|记忆)?$/);
    if (ordinal && (state === 'choose' || /删/.test(key))) {
        const index = Number(ordinal[1]) || '零一二三四五六七八九十'.indexOf(ordinal[1].replace('两','二'));
        return index >= 1 && index <= count ? {kind:'select', index:index-1} : {kind:'missing'};
    }
    if (state === 'choose') return {kind:'cancel'};
    const batch = memoryBatch(raw.replace(/[，,](?=放(?:进|在|到)?(?:冰箱|厨房|餐桌))/, ''),records,now);
    if (batch) return batch;
    const save = raw.match(/^(?:请\s*)?(?:帮我|给我|替我)?(?:记一件事|记下来|记下|记一下|记住|记个事|记录一下|记录|保存一下|保存)[\s，,。:：]*(.*)$/s);
    if (save) {
        if (!save[1].replace(/[\s\p{P}]/gu, '')) return {kind:'help'};
        return factAction(save[1], records, current, true) || {kind:'save', text:save[1]};
    }
    const shopping = shoppingAction(raw, records);
    if (shopping) return shopping;
    const purchase = purchaseAction(raw, records, now);
    if (purchase) return purchase;
    const change = changeRequest(raw, records, current, focus);
    if (change) return change;
    const deletion = key.match(/^(?:请)?(?:帮我|给我)?把?(.+?)(?:删掉|删除|删了)$/) ||
        key.match(/^(?:请)?(?:帮我|给我)?(?:删除|删掉|删|忘掉)(.+)$/);
    if (deletion) {
        const target = deletion[1].replace(/^关于/, '').replace(/(?:的?那条)?(?:的记录|的记忆)$/, '');
        if (/^(?:刚才|刚刚|上次)?(?:记下的|记的|查到的|找到的|保存的)?(?:这条|那条|它|这个|上一条|这条记录|那条记录|这条记忆|那条记忆)$/.test(target)) {
            return count === 1 ? {kind:'select', index:0} : {kind:count ? 'choose' : 'missing'};
        }
        if (!target || /全部|所有|清空|这些|那些|一条记录|一个记忆/.test(target)) return {kind:'help'};
        return {kind:'find', text:target};
    }
    if (/删|清空|^忘掉/.test(key)) return {kind:'help'};
    const fact = factAction(raw, records, current, false);
    if (fact) return fact;
    const question = raw.replace(/^(?:请问|帮我查一下|查一下|问一下|问一件事)[\s，,。:：]*/, '');
    if (/^(?:那|它|这个|刚才那件东西|现在|所以)+(?:放|放在|在|放到)?哪[里儿]?[了呢呀啊]*$/.test(key)) {
        if (current >= 0 && locationFact(records[current])) return {kind:'repeat', index:current};
        return {kind:'hint', text:'请说出要找的物品名称。'};
    }
    if (count === 1 && /^(?:那|现在|它|还|一共|总共|有|剩下|剩)*(?:多少|几)[袋包瓶盒罐个颗枚块斤份支卷箱桶本张条件只杯提排听根片把双套台盘碗克筒串捆]?[了呢啊呀]*$/.test(key)) {
        const items = quantityItems(lastText).filter(item => !focus || item.name === focus);
        if (items.length === 1) {
            const item = items[0];
            return {kind:'ask', text:item.place + item.name + key.replace(/^(?:那|现在|它|总共)+/, '')};
        }
        if (items.length > 1) return {kind:'hint', text:'这条记录有多种物品，请说出具体名称。'};
    }
    if (count === 1 && /^(?:还|那|有|剩|都)/.test(key)) {
        const places = new Set(lastText.match(/厨房|冰箱|冷冻室|冷藏室|橱柜|储藏室|储物柜|食品柜|零食柜|餐桌|背包|家里/g));
        if (places.size === 1) {
            const followUp = [...places][0] + key.replace(/^那/, '');
            if (foodQuery(followUp)) return {kind:'ask', text:followUp};
        }
    }
    return question ? {kind:'ask', text:question} : {kind:'help'};
}

// Interpret only complete, single-subject assertions. Keep people, owners and
// qualifiers in the identity; no fuzzy match is allowed to select an edit.
function locationFact(text) {
    const s = text.normalize('NFKC').trim().replace(/[。.!！]+$/, '').replace(/\s/g, '').replace(/^现在/, '');
    if (/[，,、;；。!?？]|以及|然后|还有|和|跟|并且|或者|[不没]|别把|不要|找|忘|能否|可否|可以|能不能|是不是|可能|好像|应该|打算|准备|明天|昨天|以前|之前|上次|原来|记得|请|帮我|问|怎么|什么|多少|几(?!上|里|旁|下)|哪|谁|啥|吗|呢|吧|密码|验证码|电话|号码|邮箱|账号/.test(s)) return null;
    const match = s.match(/^(?:我刚刚把|我刚把|我已经把|我把|把|将)?(.{1,18}?)(?:我)?(?:现在|刚才|刚刚|已经|又|刚)*(存放在|放在了?|放到了?|放进了?|搁在|收在|藏在|塞进了?|搬到了?|移到了?|换到了?|改放在|转移到了?|在)(.{1,36}?)了?$/);
    if (!match) return null;
    const [, subject, verb, destination] = match;
    const name = subject.replace(/^我的/, '');
    if (name.length < 1 || /^(?:我|你|他|她|大家|东西|这里|那里|现在|今天|这|那)$/.test(name) || /[要想会请让给]|正在|如果|假如|是否|帮忙/.test(name)) return null;
    if (/^(?:看|吃|做|开会|工作|玩|想|去|等|用|买|找|跑|睡|说|学习|打|听)/.test(destination)) return null;
    // Bare 在 is ambiguous, so require a familiar object or a spatial ending.
    if (verb === '在' && !/护照|钥匙|眼镜|证件|身份证|驾照|驾驶证|充电宝|移动电源|耳机|遥控器|钱包|雨伞|背包|手机|银行卡|医保卡|社保卡/.test(name) &&
        !/(里|上|下|旁|边|柜|箱|包|抽屉|架|层|室|房|门口|车库)$/.test(destination)) return null;
    const id = name.replace(/移动电源/g, '充电宝').replace(/驾驶证/g, '驾照').replace(/遥控板/g, '遥控器');
    return {name, id, destination};
}

function factAction(raw, records, current, explicit) {
    const text = raw.trim();
    if (/[?？]|吗|呢|哪里|什么|几袋|多少|有无|有没有|是不是|能否|请问|想知道|提醒我|查一下|帮我查|记不记得|还记得|还是|对不对/.test(text)) return null;
    const fresh = value => explicit ? {kind:'save', text:value} : {kind:'suggest', text:value};
    const ambiguous = {kind:'hint', text:'找到多条相关记录，暂未修改。请先查出一条，或从记录菜单中编辑。'};
    if (eventStatement(text)) {
        const index = records.findIndex(r => r === text && !/今天|明天|后天|明早|明晚|今晚/.test(text));
        return index < 0 ? fresh(text) : {kind:'known', index};
    }
    const location = locationFact(text);
    if (location) {
        const pronoun = /^(它|这个|那个|这件东西|那件东西)$/.test(location.name);
        const previous = current >= 0 ? locationFact(records[current]) : null;
        if (pronoun && !previous) return {kind:'hint', text:'请说出具体物品，我还不能确定你指的是哪一件。'};
        const subject = pronoun ? previous : location;
        const matches = [];
        records.forEach((record, index) => {
            const old = locationFact(record);
            if (old && old.id === subject.id && (!pronoun || index === current)) matches.push({old, index});
        });
        if (matches.length > 1) return ambiguous;
        if (!matches.length) return fresh(text);
        const {old, index} = matches[0];
        if (old.destination === location.destination) return {kind:'known', index};
        return {kind:'preview', index, text:pronoun ? `${subject.name}放在${location.destination}` : text};
    }
    // A stock statement with a place describes an absolute count, never a delta.
    if (!/有|剩|库存/.test(text) || /[否没不想要]|如果|计划|可能|大约|大概|好像|应该|以前|昨天|明天|[?？]/.test(text)) return null;
    const items = quantityItems(text);
    if (!items.length || !items[0].place || items.length !== (text.match(amountPattern) || []).length) return null;
    const changes = [];
    for (const item of items) {
        const found = [];
        records.forEach((record, index) => {
            for (const old of quantityItems(record)) {
                if (old.place === item.place && itemKey(old.name) === itemKey(item.name)) found.push({index, old});
            }
        });
        if (found.length > 1) return ambiguous;
        if (!found.length) continue;
        const {index, old} = found[0];
        if (old.unit !== item.unit) return {kind:'hint', text:`原来按“${old.unit}”记录，请核对单位。`};
        changes.push({index, old, item});
    }
    if (!changes.length) return fresh(text);
    const index = changes[0].index;
    if (changes.length !== items.length || changes.some(c => c.index !== index) ||
        new Set(changes.map(c => c.old.start)).size !== changes.length) {
        return {kind:'hint', text:'这些物品涉及不同记录。请分开说，每次更新一种物品。'};
    }
    let updated = records[index];
    for (const {old, item} of changes.sort((a,b) => b.old.start - a.old.start)) {
        if (old.value !== item.value) updated = updated.slice(0, old.start) + item.value + updated.slice(old.start + old.length);
    }
    return updated === records[index] ? {kind:'known', index} :
        {kind:'preview', index, text:updated, focus:items.length === 1 ? items[0].name : ''};
}

// Quantities are read from the current text each time. Offsets refer to the
// original string so a proposal only replaces the number, preserving other items.
const amountPattern = /([0-9０-９]+|[零一二两三四五六七八九十]+)\s*([袋包瓶盒罐个颗枚块斤份支卷箱桶本张条件只杯提排听根片把双套台盘碗克筒串捆])/g;
const placePattern = /厨房|冰箱|冷冻室|冷藏室|橱柜|储藏室|储物柜|食品柜|零食柜|餐桌|背包|家里|客厅|卧室|办公室|仓库|书房/g;
function integerAmount(value) {
    const s = value.normalize('NFKC').replace(/两/g, '二');
    if (/^\d{1,4}$/.test(s)) return Number(s);
    const digits = '零一二三四五六七八九';
    if (s.length === 1 && digits.includes(s)) return digits.indexOf(s);
    const parts = s.match(/^([一二三四五六七八九]?)十([一二三四五六七八九]?)$/);
    return parts ? 10 * digits.indexOf(parts[1] || '一') + digits.indexOf(parts[2] || '零') : NaN;
}
function itemKey(name) {
    return name.replace(/螺丝粉/g, '螺蛳粉').replace(/^(泡面|速食面)$/, '方便面');
}
function quantityItems(text) {
    if (/^(待购|已购)：/.test(text)) return [];
    text = text.split('\n最近补货：')[0];
    if (/密码|验证码|电话|邮箱|身份证|银行卡|取件码|账号|\d{5,}|[?？]|吃了|吃掉|买了|喝了|用掉|打算|准备|计划|需要|记得|没有|欠|借/.test(text)) return [];
    const places = new Set(text.match(placePattern));
    if (places.size > 1) return [];
    const place = [...places][0] || '';
    const items = [];
    for (const segment of text.matchAll(/[^，,、。；;\n和与]+/g)) {
        const part = segment[0];
        const amounts = Array.from(part.matchAll(amountPattern));
        if (amounts.length !== 1) continue;
        const [m] = amounts;
        const value = integerAmount(m[1]);
        if (!Number.isFinite(value)) continue;
        const prefix = part.slice(0, m.index).replace(/\s/g, '').replace(place, '')
            .replace(/^(?:在|我的|我家|我|里面|里|中|的|放着|放了|存着|库存|现在|还|剩下|剩|有|共|一共|另外|以及|[:：])+/, '');
        const suffix = part.slice(m.index + m[0].length).replace(/\s/g, '').replace(/[了！!\.]+$/, '');
        const name = suffix || prefix.replace(/(?:还剩下?|还有|有|剩下?|库存|[:：])+$/, '');
        if ((prefix && suffix) || !/^[\p{Script=Han}A-Za-z]{1,12}$/u.test(name)) continue;
        items.push({place, name, unit:m[2], value, start:segment.index + m.index, length:m[1].length});
    }
    return items;
}
function quantityAnswer(input, notes) {
    const q = input.normalize('NFKC').replace(/[\s，,。?？!！]/g, '')
        .replace(/^(?:请问|我想知道|帮我看看|我家|现在|目前)+/, '').replace(/[了呢啊呀]+$/, '');
    const amount = q.match(/(?:还剩下?|还有|有|剩下?|剩余|共计|一共)?(?:多少|几)([袋包瓶盒罐个颗枚块斤份支卷箱桶本张条件只杯提排听根片把双套台盘碗克筒串捆]?)/);
    if (!amount) return null;
    const place = q.match(placePattern)?.[0] || '';
    const name = q.replace(amount[0], '').replace(place, '').replace(/^(?:里|的|在|还有|还|有|剩下|剩|一共|现在)+/, '').replace(/(?:还|一共|现在|目前)$/, '');
    if (!name) return null;
    const found = [];
    notes.forEach((note, index) => {
        for (const item of quantityItems(note.text)) {
            if (itemKey(item.name) !== itemKey(name) || (place && place !== item.place)) continue;
            if (amount[1] && item.unit !== amount[1]) continue;
            found.push({index, item, time:note.time});
        }
    });
    if (!found.length) return null;
    found.sort((a,b) => b.time - a.time);
    const result = {indices:[...new Set(found.map(f => f.index))], candidates:[]};
    if (found.length === 1) {
        const {name, value, unit, place} = found[0].item;
        result.summary = `按记录，${place}${name}还剩${value}${unit}。`;
        result.focus = name;
    }
    return result;
}

function changeRequest(raw, records, current, focus) {
    const text = raw.replace(/[。！!]+$/, '').replace(/^(?:请|帮我|给我)+/, '');
    if (/^(?:撤销|撤回|还原)(?:刚才的?|上一次的?|上次的?|这次的?)?(?:修改|更新)$/.test(text)) return {kind:'undo'};
    if (/^(?:查看|看看|查一下)?(?:这条的?)?(?:修改历史|更新历史|历史版本)$/.test(text)) return {kind:'history'};
    const hint = text => ({kind:'hint', text});
    if (/[?？]/.test(text) || /(?:吗|了吗|呢)$/.test(text)) return null;
    const rewrite = text.match(/^(?:把|将)?(.*?)(?:修改为|更新为|改为|改成|修改成|更新成)[，,:：\s]*(.+)$/s);
    if (rewrite) {
        const target = rewrite[1].replace(/^关于/, '').replace(/(?:的记录|的记忆|那条记录)$/, '').trim();
        const value = rewrite[2].trim();
        const context = /^(?:刚才|刚刚)?(?:那条|这条|它|上一条)?$/.test(target);
        let index = current;
        if (!context) {
            const matches = records.flatMap((record, i) => record.includes(target) ? [i] : []);
            if (matches.length !== 1) return hint('没有唯一匹配的记录，请先查出一条，再说“把这条改成”加完整新内容。');
            index = matches[0];
        }
        if (index < 0 || !records[index]) return hint('请先查出一条要修改的记录。');
        if (!value.replace(/[\s\p{P}]/gu, '')) return hint('请说出完整的新内容。');
        // A bare count updates the referenced item, never the entire sentence.
        const count = value.match(amountPattern);
        if (!count || count[0] !== value) return {kind:'preview', index, text:value};
        return adjustQuantity('set', value, context ? '' : target, records, index, focus);
    }
    const q = text.normalize('NFKC').replace(/[\s,，]/g, '').replace(/^(?:我|今天|刚才|刚刚|刚|又|再|已经)+/, '');
    const change = q.match(/^(.*?)(吃掉|喝掉|用掉|消耗|拿走|拿了|取走|送出|减少|减去|吃|喝|用了|买回|买入|买|补充|补货|增加|加上|补)(?:了)?(.+)$/);
    if (!change || !change[3].match(amountPattern)) return null;
    const operation = /^(买|补|增|加)/.test(change[2]) ? 'add' : 'subtract';
    return adjustQuantity(operation, change[3], change[1].replace(/(?:又|已经|刚才)$/, ''), records, current, focus);
}

function adjustQuantity(operation, tail, subject, records, current, focus) {
    const hint = text => ({kind:'hint', text});
    const amounts = Array.from(tail.matchAll(amountPattern));
    if (amounts.length !== 1 || amounts[0].index !== 0) return hint('请一次只说一种物品的整数数量和单位。');
    const [m] = amounts;
    const amount = integerAmount(m[1]);
    if (!Number.isFinite(amount) || (amount === 0 && operation !== 'set')) return hint('这个数量无法处理，请核对原记录。');
    const description = subject + tail.slice(m[0].length);
    const place = description.match(placePattern)?.[0] || '';
    const name = description.replace(place, '').replace(/^(?:在|里|的|把|从)+/, '').replace(/的$/, '');
    if (!name && current < 0) return hint('请告诉我物品名称，例如“吃了两袋泡面”。');
    const options = [];
    records.forEach((text, index) => {
        if ((!name || operation === 'set') && index !== current) return;
        for (const item of quantityItems(text)) {
            if (place && place !== item.place) continue;
            const target = name || focus;
            if (target && itemKey(target) !== itemKey(item.name)) continue;
            options.push({index, item});
        }
    });
    if (!options.length) return hint('没有找到对应的数量记录。请先记下物品、数量和单位。');
    if (options.length > 1) return hint('有多个可能的目标，请说出物品名称和地点，或在记录菜单里编辑。');
    const {index, item} = options[0];
    if (m[2] !== item.unit) return hint(`原记录的单位是“${item.unit}”，请使用同一单位。`);
    const value = operation === 'set' ? amount : item.value + (operation === 'add' ? amount : -amount);
    if (value < 0) return hint(`记录中只有${item.value}${item.unit}${item.name}，请核对数量。`);
    if (value > 9999) return hint('结果超出支持范围，请手动编辑。');
    const original = records[index];
    return {kind:'preview', index, focus:item.name,
        text:original.slice(0, item.start) + value + original.slice(item.start + item.length)};
}

// A dated purchase is evidence for a stock change. Keep it separate from the
// editable balance so that later usage cannot rewrite the amount purchased.
function purchaseAction(raw, records, now) {
    const value = raw.normalize('NFKC').replace(/[\s,，]/g, '').replace(/[。!！]+$/, '');
    const match = value.match(/^(今天|刚才|刚刚)?(媳妇|妻子|太太|老婆|老公|妈妈|爸爸|我|[小老][王李陈张刘赵])?(?:又|刚刚|刚)?买(?:回来|回)?了(.+?)放(?:进|在|到)?了?(.+?)(?:里|里面)?了?$/);
    if (!match) return null;
    match[4] = match[4].replace(/上$/, '');
    if (match[4].match(placePattern)?.[0] !== match[4]) return null;
    const [, , who, detail, place] = match;
    const amounts = Array.from(detail.matchAll(amountPattern));
    if (amounts.length !== 1 || amounts[0].index !== 0) return null;
    const [quantity, number, unit] = amounts[0];
    const name = detail.slice(quantity.length);
    if (!/^[\p{Script=Han}A-Za-z]{1,12}$/u.test(name) || /和|或|没|不|吗|哪|什么|剩|还|多少/.test(name)) return null;
    const amount = integerAmount(number);
    if (!(amount > 0)) return null;
    const date = new Date(now);
    const evidence = `\n最近补货：${date.getFullYear()}年${date.getMonth()+1}月${date.getDate()}日${who || ''}买了${detail}`;
    const exists = records.some(r => quantityItems(r).some(i => i.place === place && itemKey(i.name) === itemKey(name)));
    if (!exists) return {kind:'suggest', text:`${place}有${amount}${unit}${name}${evidence}`};
    const action = adjustQuantity('add', detail, place, records, -1, '');
    if (action.kind === 'preview') action.text = action.text.split('\n最近补货：')[0] + evidence;
    return action;
}

function eventStatement(text) {
    if (/什么|怎么|多少|哪|几点|谁|吗|呢|吧|[?？]|是不是|不|没|可能|好像|如果|记得|提醒我|取消|查一下|帮我/.test(text)) return false;
    return /^(?:今天|明天|后天|明早|明晚|今晚|(?:下|这)?(?:周|星期)[一二三四五六日天]|\d{1,2}月\d{1,2}[日号])/.test(text) &&
        /开会|见面|取快递|看牙|体检|复查|复诊|吃饭|吃晚饭|出差|约了|去.{2,}|打疫苗|面试|上课|接孩子/.test(text);
}

function memoryCategory(text) {
    if (/^(待购|已购)：/.test(text)) return '购物清单';
    if (quantityItems(text).some(i => i.place)) return '库存';
    if (locationFact(text)) return '物品位置';
    if (eventStatement(text) || /会议|预约|日程|生日/.test(text)) return '日程';
    if (/联系人|电话|邮箱|喜欢|妈妈|爸爸|老婆|媳妇|老公/.test(text)) return '人物';
    return '其他';
}

// A shopping entry keeps its status in plain text for compatibility with v1 backups.
function shoppingAction(raw, records) {
    const q = raw.normalize('NFKC').replace(/[\s。!！]/g,'').replace(/^(?:请|帮我|给我)+/, '');
    const match = q.match(/^(?:购物清单(?:添加|加入|加上|增加|记上)?|加入购物清单|添加到购物清单)[:,]?(.+)$/) ||
        q.match(/^(?:把|将)?(.+?)(?:加入|加到|添加到)购物清单$/);
    if (!match || /什么|啥|哪|谁|几[个袋盒]|有没|多少|吗|呢|查|删除|删掉|清空|取消|不要|[?？]|^(?:有|还|都|看|是|为空)/.test(match[1])) return null;
    const name = match[1].replace(/^[,:]/,'');
    if (!name || name.length > 80) return {kind:'hint',text:'请说出简短的商品名。'};
    const index = records.indexOf('待购：' + name);
    return index < 0 ? {kind:'suggest',text:'待购：' + name} : {kind:'known',index};
}

function memoryInsights(records) {
    const categories = [], subjects = new Map(), conflicts = new Set();
    function observe(key, value, index) {
        const group = subjects.get(key) || {values:new Set(), indices:[]};
        group.values.add(value);
        group.indices.push(index);
        subjects.set(key,group);
    }
    records.forEach((text, index) => {
        categories.push(memoryCategory(text));
        if (/^(待购|已购)：/.test(text)) return;
        const location = locationFact(text);
        if (location) observe('location:' + location.id, location.destination, index);
        for (const item of quantityItems(text)) {
            if (item.place) observe(`stock:${item.place}:${itemKey(item.name)}`, item.value + item.unit, index);
        }
    });
    for (const group of subjects.values()) {
        if (group.values.size > 1 && new Set(group.indices).size > 1) {
            for (const index of group.indices) conflicts.add(index);
        }
    }
    return {categories, conflicts:[...conflicts].sort((a,b) => a-b)};
}

function inventoryOverview(inventory, indices, notes) {
    const lines = [], seen = new Map();
    let conflict = false;
    for (const index of indices) {
        const row = notes[index];
        const items = quantityItems(row.text).filter(item => item.place === inventory.place && inventory.classify(item.name) === 'match');
        if (!items.length) { lines.push(row.text.slice(0,80)); continue; }
        for (const item of items) {
            const id = itemKey(item.name), balance = item.value + item.unit;
            if (seen.get(id) === balance) continue;
            if (seen.has(id)) conflict = true;
            seen.set(id,balance);
            if (item.value > 0) lines.push(item.name + balance);
        }
    }
    const warning = conflict ? '有同一物品的数量不一致，请核对原文。' : '';
    if (!lines.length) return `${inventory.place}里这类物品的记录余量都为零。`;
    return warning + `按${indices.length}条记录，${inventory.place}相关内容有` + lines.slice(0,8).join('、') + (lines.length>8 ? '等。' : '。');
}


function mealOverview(q, notes) {
    if (!/饿了|凑合吃|能做什么饭|可以做什么菜|能吃点什么|吃点啥好/.test(q) ||
        /不饿|没饿|想买|外卖|推荐餐厅|过敏|不能吃|忌口|喜欢|明天|昨天|以前|上次/.test(q)) return null;
    const locations = q.match(placePattern) || [];
    const places = locations.length && !locations.includes('家里') ? locations :
        ['厨房','冰箱','冷冻室','冷藏室','橱柜','储藏室','食品柜','零食柜','餐桌','家里'];
    const classify = foodQuery('厨房有什么吃的').classify;
    const indices = [], foods = new Map();
    let conflict = false;
    notes.forEach((note,i) => {
        for (const item of quantityItems(note.text)) {
            if (!places.includes(item.place) || classify(item.name) !== 'match') continue;
            const key = item.place + ':' + itemKey(item.name);
            const previous = foods.get(key);
            if (previous && (previous.value !== item.value || previous.unit !== item.unit)) conflict = true;
            foods.set(key,item);
            if (indices[indices.length-1] !== i) indices.push(i);
        }
    });
    if (!indices.length) return null;
    const available = [...foods.values()].filter(item => item.value > 0);
    const list = available.slice(0,8).map(item => `${item.place}的${item.name}${item.value}${item.unit}`).join('、');
    const summary = conflict ? '有同一种食材的余量不一致，请先核对库存。' :
        list ? `按库存记录，有${list}${available.length > 8 ? '等' : ''}。` : '找到的食材记录余量都是零。';
    return {indices,candidates:[],summary};
}

// Stage every clause against a private working copy. Return only final versions
// of changed rows, with original indices, so iOS can commit once after review.
function memoryBatch(input, records, now) {
    if (/[?？]|吗|呢|如果|要不要|没|不|打算|准备|计划|可能|删|取消|还是|或者|改成|改为|帮我查|查一下|多少|什么|谁|哪/.test(input)) return null;
    const text = input.trim().replace(/^(?:请)?(?:帮我)?(?:记一下|记住|记下|记录一下)[，,：:\s]*/, '');
    const expanded = /^(?:今天|我|刚才|刚刚)*(?:吃|喝|用|取走|拿|买|增加|减少)/.test(text) ?
        text.replace(/和(?=[零一二两三四五六七八九十\d])/g, '，') : text;
    const parts = expanded.split(/[，,。；;、]|然后|另外|并且/)
        .map(v => v.trim().replace(/^(?:另外|再|又|还|然后)+/, '')).filter(Boolean);
    if (parts.length < 2) return null;
    // A pause between counts in one inventory sentence is not a second instruction.
    if (/有|剩|库存/.test(parts[0]) && quantityItems(parts[0]).length &&
        parts.slice(1).every(part => part.search(amountPattern) === 0 && !part.match(placePattern))) return null;
    const blocked = {kind:'hint',text:'有一项无法核对，整组都未修改。请分开说明物品、数量和地点。'};
    if (parts.length > 8) return {kind:'hint',text:'一次最多处理八项，请分几次说。'};
    const work = records.slice(), touched = new Set();
    let verb = '', started = false, eventDay = '';
    for (let clause of parts) {
        if (eventDay && /^(?:上午|下午|中午|晚上|早上)/.test(clause)) clause = eventDay + clause;
        eventDay = eventStatement(clause) ? clause.match(/^(今天|明天|后天|(?:下|这)?周[一二三四五六日天])/)?.[0] : '';
        const change = clause.match(/^(?:今天|我|刚才|刚刚)*(吃掉|吃|喝掉|喝|用掉|用了|取走|拿走|拿|买|增加|减少)了?/);
        if (change) verb = change[0];
        else if (verb && clause.search(amountPattern) === 0) clause = verb + clause;
        else verb = '';
        const action = purchaseAction(clause,work,now) || changeRequest(clause,work,-1,'') ||
            shoppingAction(clause,work) || factAction(clause,work,-1,false);
        if (!action || !['preview','suggest','known'].includes(action.kind)) {
            if (action?.kind === 'hint' && (started || verb)) return {kind:'hint',text:action.text + '整组未修改。'};
            return started ? blocked : null;
        }
        started = true;
        if (action.kind === 'known') continue;
        const index = action.kind === 'suggest' ? work.length : action.index;
        if (index === undefined || index < 0 || index > work.length) return blocked;
        if (index < work.length && touched.has(index) && !quantityItems(work[index]).length) return blocked;
        work[index] = action.text;
        touched.add(index);
    }
    const changes = [...touched].filter(i=>records[i] !== work[i]).map(i=>({index:i<records.length?i:-1,text:work[i]}));
    return changes.length ? {kind:'batch',changes} : {kind:'hint',text:'这些内容已经记过了。'};
}

// A correction describes total use since the original snapshot, never a second deduction.
function correctConsumption(input, originals, proposals) {
    const correction = input.replace(/[。！!]+$/, '').replace(/^(?:不对|其实|更正)[，,\s]*/, '');
    if (!/^(?:[\p{Script=Han}A-Za-z]{1,12})?(?:吃了|喝了|用了|用掉了|吃掉了|拿了)/u.test(correction) ||
        /没|不|可能|吗|呢|还要|再|又|[?？]/.test(correction)) return null;
    const replacement = changeRequest(correction, originals, -1, '');
    if (replacement?.kind !== 'preview') return null;
    const index = replacement.index;
    const target = items => items.find(i => i.name === replacement.focus);
    const old = target(quantityItems(originals[index]));
    const next = target(quantityItems(replacement.text));
    const items = quantityItems(proposals[index]);
    const proposed = target(items);
    if (!old || !next || !proposed || proposed.value >= old.value || old.unit !== proposed.unit ||
        items.filter(i => i.name === proposed.name).length !== 1) return null;
    const text = proposals[index];
    return {index, text:text.slice(0, proposed.start) + next.value + text.slice(proposed.start + proposed.length)};
}
