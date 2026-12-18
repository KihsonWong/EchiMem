// Runs unmodified in JavaScriptCore and Node. Return indices, never invented answers.
// All timestamps are Unix milliseconds. Use local calendar days, including across DST.
function recall(question, notes, now) {
    return recallPlan(question, notes, now).indices;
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
    const target = dates(q, now, new Date(now).getFullYear())[0];
    const dated = target !== undefined;
    const period = q.match(periodPattern)?.[0];
    const aboutRecording = /记下|记过|记了|记的|记录|说过|说了|说的|告诉过/.test(q);
    const subject = q.replace(datePattern, '').replace(periodPattern, '');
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
        const events = dates(text, note.time, new Date(target).getFullYear());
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

    notes.forEach((note, index) => {
        const text = clean(note.text);
        if (!matchesDay(note, text) || !eligible(text)) return;
        const relevance = score(text);
        if (relevance) hits.push({index, relevance, time: note.time});
        else if (allowRelated && !/密码|验证码|取件码|电话|邮箱|身份证|银行|卡号|账号|\d{5,}/.test(text)) {
            candidates.push(index);
        }
    });
    hits.sort((a, b) => b.relevance - a.relevance || b.time - a.time || a.index - b.index);
    const indices = (latest ? hits.slice(0, 1) : hits).map(hit => hit.index);
    return { indices, candidates: hits.length ? [] : candidates };
}
