// Runs unmodified in JavaScriptCore and Node. Return indices, never invented answers.
// All timestamps are Unix milliseconds. Use local calendar days, including across DST.
function recall(question, notes, now) {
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
    function clean(text) {
        return text.normalize('NFKC').toLowerCase()
            .replace(/[\s\p{P}\p{S}]/gu, '')
            .replace(/([昨今明])([早晚])上?/g, '$1天$2上')
            .replace(/星期|礼拜/g, '周').replace(/周天/g, '周日')
            .replace(/母亲|老妈|我妈妈?/g, '妈妈').replace(/父亲|老爸|我爸爸?/g, '爸爸')
            .replace(/太太|妻子/g, '老婆').replace(/丈夫/g, '老公')
            .replace(/手机号码?|电话号码?|联络方式|联系方式/g, '电话')
            .replace(/快递取件码|快递码/g, '取件码').replace(/最爱吃|爱吃/g, '喜欢吃')
            .replace(/无线网(?:络)?/g, 'wifi').replace(/开会/g, '会议')
            .replace(/汽车|轿车/g, '车').replace(/停车位|车位|停车(?!场)/g, '车停')
            .replace(/存放|搁/g, '放');
    }
    const q = clean(question);
    if (!q) return [];
    const target = dates(q, now, new Date(now).getFullYear())[0];
    const dated = target !== undefined;
    const period = q.match(periodPattern)?.[0];
    const aboutRecording = /记下|记过|记了|记的|记录|说过|说了|说的|告诉过/.test(q);
    const subject = q.replace(datePattern, '').replace(periodPattern, '');
    const overview = /^(请|帮我|我|你|都|还|最近|刚才|刚刚|上次|最后一条|之前|的|是|给我|看看|回顾|有|需要|要|做|记住|记下|记过|记得|记录|记|说过|说|了|些|什么|哪些|啥|内容|事情|事|安排|计划|吗|呢|啊)+$/.test(subject);
    const list = overview && (dated || /最近|最后一条|刚才|刚刚|上次|记|说/.test(q));
    const latest = list && /刚才|刚刚|上次|最后一条/.test(q);
    const particles = /[我你的把被给了过是在到着将]/g;
    let key = subject
        .replace(/请问|请|帮我|给我|告诉我|提醒我|查一查|查一下|找一下|想问一下|知道|记不记得|还记得|记得|记下|记录|记过|记的|说过|说的|上次|刚才|之前|最近|后来|到底|现在|有没有|那个/g, '')
        .replace(/什么时候|什么地方|什么位置|什么时间|哪一天|哪一层|哪一[个次]|哪里|哪儿|哪天|几月|几号|几点钟?|几分|几时|多少|多久|什么|怎么|哪些|哪|谁|啥|吗|呢|呀|啊|来着|一下/g, '')
        .replace(particles, '').replace(/^(?:需要|要)?[和跟与]/, '')
        .replace(/(放置|放进|放入|放|位于|位置|开始|有|叫|时间|日期|安排|要|做|还|都|事)+$/, '');
    if (dated && /^(要)?去$/.test(key)) key = '去';
    else key = key.replace(/放?去$/, '');
    if (key === '车' && /哪|位置/.test(q)) key = '车停';
    if (!list && !key) return [];

    function matchesDay(note, text) {
        // “昨天记了什么” uses the save time. “今天有什么安排” uses the event day.
        if (aboutRecording) {
            if (dated && day(note.time) !== target) return false;
            if (!period) return true;
            const hour = new Date(note.time).getHours();
            const [from, to] = periods[period];
            return hour >= from && hour < to;
        }
        if (period && !text.includes(period)) return false;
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
    const hits = [];
    notes.forEach((note, index) => {
        const text = clean(note.text);
        if (!matchesDay(note, text)) return;
        const relevance = score(text);
        if (relevance) hits.push({index, relevance, time: note.time});
    });
    hits.sort((a, b) => b.relevance - a.relevance || b.time - a.time || a.index - b.index);
    return (latest ? hits.slice(0, 1) : hits).map(hit => hit.index);
}
