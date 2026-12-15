const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../EchoMemo/Recall.js'), 'utf8');
const recall = vm.runInNewContext(source + '\nrecall');
const now = new Date(2026, 11, 15, 10).getTime();
function note(text, age = 0) { return { text, time: now - age * 3600000 }; }
const notes = [
    note('上午买了一个新书包'),
    note('车钥匙在玄关的抽屉里', 1),
    note('我把车钥匙放进了蓝色背包', 2),
    note('妈妈的生日是六月八日', 3),
    note('我把车停在了地库 B2 区 68 号', 4),
    note('明天下午三点跟小王开会', 5),
    note('护照放在书柜第二层', 6),
    note('小李的手机号是 12345', 7),
    note('明天早上去取快递', 24),
    note('12月16日去图书馆', 25),
    note('周五的项目评审会议改到下午两点了', 26),
    note('银行卡在书桌里', 27)
];
for (const [question, expected] of [
    ['我把车钥匙放哪儿了？', [1,2]], ['我的钥匙在哪里？', [1,2]],
    ['还记得我把护照放在什么地方了吗？', [6]], ['护照在哪一层', [6]],
    ['我的车停在哪儿了', [4]], ['车位在哪', [4]],
    ['我妈的生日是几月几号？', [3]], ['母亲什么时候过生日？', [3]],
    ['小李的电话号码是多少？', [7]], ['小王几点开会', [5]],
    ['周五会议几点？', [10]], ['明天的会议是几点？', [5]],
    ['明天有什么安排？', [5,9]], ['今天要做什么？', [8]],
    ['昨天我记了什么？', [8,9,10,11]], ['昨天我说过什么？', [8,9,10,11]],
    ['我最近记了哪些事？', notes.map((_, i) => i)], ['快递', [8]],
    ['我的医保卡放在哪儿了？', []], ['小张的生日是什么时候', []],
    ['今天的会议是几点', []], ['钥匙扣在哪儿', []], ['护照号码是多少', []],
    ['？', []], ['', []], ['在哪儿呢？', []], ['今天天气怎么样？', []]
]) test(question || '空白', () => assert.deepEqual(Array.from(recall(question, notes, now)), expected));
test('按记录时间排序，不依赖存储顺序', () => {
    assert.deepEqual(Array.from(recall('钥匙', [notes[2], notes[1]], now)), [1, 0]);
});
test('换年后，昨天说的明天就是今天', () => {
    const morning = new Date(2027, 0, 1, 9).getTime();
    assert.deepEqual(Array.from(recall('今天要去哪里', [{text:'明天去公园', time: morning - 43200000}], morning)), [0]);
});
test('空库', () => assert.equal(recall('护照在哪', [], now).length, 0));
test('全角字符和大小写', () => assert.equal(recall('wifi密码', [note('ＷｉＦｉ 密码在路由器背面')], now).length, 1));
for (const [question, expected] of [
    ['我刚才说了什么？', [0]], ['最后一条记录是什么？', [0]],
    ['帮我查一下，和小王的会议什么时候开始？', [5]], ['跟小王几时开会？', [5]],
    ['我昨天记下的会议是什么？', [10]], ['我昨天记的快递在哪里？', [8]],
    ['我明天需要做什么？', [5,9]], ['12月16日有什么安排？', [5,9]],
    ['明天我要和谁开会？', [5]], ['我明天几点和小王开会？', [5]],
    ['我的汽车在哪里', [4]], ['把车停哪了', [4]], ['停车场在哪儿', []],
    ['明天去哪里？', [9]], ['上次说的那个护照呢', [6]], ['护照被我放到哪里去了', [6]],
    ['小李电话几号', [7]], ['叫我回忆一下钥匙在哪里', []], ['我今天早上记了什么', [0,1,2,3,4]],
    ['帮我找一下小王的电话号码', []], ['什么', []]
]) test(question, () => assert.deepEqual(Array.from(recall(question, notes, now)), expected));
for (const [question, text] of [
    ['我妈妈生日是哪天？', '我妈的生日是八月十号'],
    ['小明喜欢吃什么？','小明最爱吃苹果'], ['小王的快递码是多少？', '小王的取件码是 8103'],
    ['今天去哪儿？', '今天去公园'], ['大门的钥匙我搁哪了？', '大门钥匙放在鞋柜里'],
    ['我的眼镜放在什么位置', '眼镜在床头柜里'], ['无线网密码是什么？','Wi-Fi 密码写在路由器背面']
]) test(question, () => assert.deepEqual(Array.from(recall(question, [note(text)], now)), [0]));
