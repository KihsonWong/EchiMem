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

const plan = vm.runInNewContext(source + '\nrecallPlan');
const everyday = [
    '备用车钥匙在进门的鞋柜里', '出国用的护照收在卧室抽屉里',
    '周五下午两点和小王开项目评审会', '周四下午三点和小李开会',
    '爸的驾照在书柜第一层', '老妈的生日是六月八号', '公司 Wi-Fi 密码在前台贴着',
    '宽带师傅的手机号是 12345', '我的眼镜放在床头柜上', '汽车停在地下停车场B2区68号',
    '明早九点去口腔医院看牙', '下周三去做全身体检', '蓝牙耳机放在黑色双肩包里',
    '小李的邮箱是 li@example.com', '小王的取件码是 8612', '小王明天要去取快递',
    '张三上周借了我两百块钱', '客厅电视的遥控器在沙发缝里', '媳妇爱吃草莓',
    '下个月要给汽车做保养', '我把移动电源放在了行李箱里', '周五上午小王去爬山',
    '明天要买牛奶和面包', '今晚跟老张吃晚饭', '门禁卡在书桌上', '带狗去宠物医院打疫苗',
    '航班是周二早上八点从上海起飞', '车钥匙扣在厨房', '小王不喜欢吃甜品',
    '我的社保卡放在了衣柜里', '小李的电话是 555', '小王的生日是八月十日', '小王爱吃烤鸭'
].map((text, index) => note(text, index / 100));
for (const [question, expected] of [
    ['我有点想不起来了，帮我找找那把备用汽车钥匙', [0]], ['我把车钥匙给放哪去了来着', [0]],
    ['出境要用的证件我收哪儿了？', [1]], ['我的护照跑哪儿去了？', [1]],
    ['会议时间，周五跟小王的那场', [2]], ['和小王那场会定在几点啊', [2]],
    ['星期五下午的项目评审几点开始', [2]], ['小李周四啥时候碰头？', [3]],
    ['我爸的驾驶证收在哪儿？', [4]], ['我母亲的生辰是哪一天？', [5]],
    ['怎么连公司的无线网？', [6]], ['装宽带的师傅怎么联系？', [7]],
    ['在哪儿能找到我的眼镜？', [8]], ['车子停在几号车位？', [9]],
    ['车停在哪一层来着？', [9]], ['明天上午的牙医预约是几点？', [10]],
    ['我是什么时候去检查身体？', [11]], ['耳机蓝牙的放哪了？', [12]],
    ['能不能告诉我小李的电子邮件地址？', [13]], ['取快递的验证码，小王的那个', [14]],
    ['张三欠我多少钱？', [16]], ['电视遥控板找不到了', [17]], ['我太太喜欢吃啥？', [18]],
    ['充电宝被我塞到哪里了？', [20]], ['我明天得买点啥？', [22]],
    ['今天晚上约了谁吃饭？', [23]], ['给狗打预防针的事', [25]], ['我的飞机几点起飞？', [26]],
    ['小王爱吃什么？', [32]], ['小王不爱吃什么？', [28]], ['我的社会保障卡在哪儿', [29]],
    ['小王的电话号码呢', []], ['小李的取件码呢', []], ['小李周五开会时间？', []],
    ['明天下午去看牙吗？', []], ['身份证在哪', []], ['小李的生日是几号', []],
    ['我的耳机充电盒放在哪儿了', []], ['车钥匙扣在哪', [27]], ['小王的邮箱地址是啥？', []],
    ['小王的取件码是8613吗', []], ['我家的wifi密码', []], ['小李欠我多少', []]
]) test('口语 · ' + question, () => assert.deepEqual(Array.from(recall(question, everyday, now)), expected));

for (const [q, text] of [
    ['明天有什么事情要办', '明天要看医生'], ['明天有啥事儿', '明天去银行存款'],
    ['我下次去看牙是什么时候', '周三去看牙'], ['公司无线网口令是多少', '公司wifi密码是111'],
    ['我在哪儿停的车', '汽车停在B2'], ['我想不起来钥匙放哪儿了', '钥匙在包里'],
    ['那个放在桌上的东西是什么', '书放在桌上'], ['我把充电宝放哪儿了', '移动电源在包里'],
    ['帮我回想一下我把驾驶证放在哪了', '驾照在钱包里'], ['小王明天约我干嘛', '我明天跟小王谈合作'],
    ['我的车子停在哪一个地方', '车停在院子里'], ['你还记得我把眼镜放哪了不', '眼镜在床头柜'],
    ['你帮我想一下，我的书包搁什么地方了', '书包在门口'], ['小李的电话号码你还记得吗', '小李的手机号写在信封上'],
    ['周五的会约在什么时间', '周五开会'], ['我把身份证收到哪儿去了', '身份证在蓝包里'],
    ['黑色双肩包里有什么？', '蓝牙耳机放在黑色背包里'], ['今天要办啥事儿？','今天寄快递']
]) test('日常问法 · ' + q, () => assert.deepEqual(Array.from(recall(q, [note(text)], now)), [0]));

for (const [q, texts, expected] of [
    ['我明天要去哪里散心', ['今天去公园散步', '明天去海边逛逛', '前天坐船'], [1]],
    ['小王上次约我干什么', ['小李约我吃饭', '小王一起爬山', '小王的取件码是1234'], [1]],
    ['小王的生日几号', ['小李生日明天', '小王的晚饭'], []],
    ['钥匙扣在哪', ['钥匙在抽屉里'], []], ['护照号码', ['护照在包里'], []],
    ['我的医保卡在哪', ['银行卡在包里'], []], ['小李的电话多少', ['小王的电话是123'], []],
    ['我把水壶落在什么地方了', ['密码是4444', '卡号在桌上', '备用水瓶在包里'], [2]],
    ['今天和小王开会', ['今天跟小王开会', '小王去开研讨会'], []],
    ['???', ['取件码是123'], []]
]) test('模型候选 · ' + q, () => {
    const result = plan(q, texts.map(text => note(text)), now);
    assert.deepEqual(Array.from(result.candidates), expected);
});

test('口语示例和方向不同的借款', () => {
    assert.deepEqual(Array.from(recall('我的充电宝搁哪儿了？', [note('我把移动电源放在行李箱里了。')], now)), [0]);
    assert.deepEqual(Array.from(recall('张三欠我多少钱', [note('我欠张三100元'),note('张三向我借了50元')], now)), [1]);
});
test('停车场不应被车位的同义词替换', () => {
    assert.deepEqual(Array.from(recall('我的停车场叫什么', [note('小区停车场叫星光车库')], now)), [0]);
});

for (const [q, text] of [
    ['明天找谁开会', '明天小王开会'], ['帮我查查上次约的牙医在几点', '明天去看牙医'],
    ['帮我看看我的车停在哪里', '我的车停在地库'], ['你还记得我把眼镜放哪里了嘛', '我把眼镜放在桌上'],
    ['那个快递包裹在哪拿', '包裹放在门卫了'], ['我有什么需要买的东西', '需要买苹果'],
    ['这个周五的安排是什么', '周五有会议'], ['我们什么时候去医院复查', '周五去医院复诊'],
    ['周六去哪儿吃饭', '周六在西湖边吃晚饭'], ['我周五跟小王几点开会', '周五和小王下午三点见面开会']
]) test('省略和语序 · ' + q, () => assert.deepEqual(Array.from(recall(q, [note(text)], now)), [0]));

const pantry = [
    note('厨房还有两袋方便面和3袋螺蛳粉', 2),
    note('冰箱里有三个苹果和两盒牛奶'),
    note('厨房水池下面放着洗洁精'),
    note('一盒饼干放在厨房的柜子里', 1),
    note('厨房有一台面包机和两个方便面碗'),
    note('厨房的 Wi-Fi 密码是苹果12345'),
    note('厨房放了三瓶可乐'),
    note('厨房昨天还有一包挂面', 24)
];
for (const [q, expected] of [
    ['厨房还有什么吃的？', [3,0,7]], ['厨房里还剩下哪些食物', [3,0,7]],
    ['厨房里有啥能吃的东西？', [3,0,7]], ['帮我看看厨房还有没有吃的', [3,0,7]],
    ['厨房还能吃点啥', [3,0,7]], ['冰箱里可以喝些什么', [1]],
    ['还有什么吃的在厨房？', [3,0,7]], ['今天厨房还有什么可以吃的', [3,0]],
    ['厨房里还有什么零食', [3]], ['厨房还有什么喝的', [6]],
    ['冰箱里有哪些水果？', [1]], ['冰箱还有啥饮料？', [1]],
    ['厨房还有哪些水果', []], ['厨房还有方便面吗', [0]],
    ['厨房的洗洁精放在哪了', [2]]
]) test('按地点找食物 · ' + q, () => assert.deepEqual(Array.from(recall(q, pantry, now)), expected));

for (const food of ['方便面', '螺蛳粉', '泡面', '鸡蛋', '速冻水饺', '西红柿', '吐司']) {
    test('离线识别食物 · ' + food, () => {
        assert.deepEqual(Array.from(recall('厨房还有什么吃的', [note(`厨房有一些${food}`)], now)), [0]);
    });
}

test('按地点找食物时语义候选也要检查地点和隐私', () => {
    const texts = ['厨房有一袋新口味的特产', '卧室有一袋薯片', '厨房的密码是苹果', '厨房有洗洁精'];
    const result = plan('厨房还有什么吃的', texts.map(text => note(text)), now);
    assert.deepEqual(Array.from(result.indices), []);
    assert.deepEqual(Array.from(result.candidates), [0]);
});

test('厨房没有水果时不把其他类别交给模型猜', () => {
    const result = plan('厨房有哪些水果', pantry, now);
    assert.deepEqual(Array.from(result.candidates), []);
});

test('包含多种食物和数量的记录在没有语义模型时直接命中', () => {
    const result = plan('厨房还有什么吃的', [note('厨房还有两袋方便面和3袋螺蛳粉')], now);
    assert.deepEqual(Array.from(result.indices), [0]);
    assert.deepEqual(Array.from(result.candidates), []);
});

const turn = vm.runInNewContext(source + '\nconversationTurn');
for (const [input, state, count, kind, value] of [
    ['记一下，厨房有两袋泡面', 'normal', 0, 'save', '厨房有两袋泡面'],
    ['帮我记住：A-1 在门口。', 'normal', 0, 'save', 'A-1 在门口。'],
    ['厨房还有什么吃的？', 'normal', 1, 'ask', '厨房还有什么吃的？'],
    ['问一下，护照在哪？','normal',0,'ask','护照在哪？'],
    ['记一下', 'normal', 0, 'help'], ['删除', 'normal', 1, 'help'],
    ['删除关于护照的记录', 'normal', 0, 'find', '护照'],
    ['删掉刚才那条', 'normal', 1, 'select', 0], ['把刚才那条删掉', 'normal', 1, 'select', 0],
    ['删除那条', 'normal', 0, 'missing'], ['删掉它', 'normal', 2, 'choose'],
    ['删除第二条', 'normal', 2, 'select', 1], ['第一条', 'choose', 2, 'select', 0],
    ['第2条', 'choose', 2, 'select', 1], ['第三条', 'choose', 2, 'missing'],
    ['确认删除', 'choose', 2, 'help'], ['取消', 'confirm', 1, 'cancel'],
    ['不要确认删除', 'confirm', 1, 'cancel'], ['确认删除。', 'confirm', 1, 'remove'],
    ['确认删除', 'normal', 1, 'help'], ['好', 'confirm', 1, 'cancel'],
    ['记一下别的事情', 'confirm', 1, 'cancel'], ['删除全部记录', 'normal', 1, 'help'],
    ['把所有记录删掉', 'normal', 1, 'help'], ['结束对话', 'confirm', 1, 'end']
]) test(`对话 · ${state} · ${input}`, () => {
    const action = turn(input, state, count);
    assert.equal(action.kind, kind);
    assert.equal(action.text ?? action.index, value);
});

test('连续对话沿用明确地点，新的地点优先', () => {
    const context = '厨房有两袋方便面';
    assert.equal(turn('还有什么吃的', 'normal', 1, context).text, '厨房还有什么吃的');
    assert.equal(turn('冰箱还有什么吃的', 'normal', 1, context).text, '冰箱还有什么吃的');
    assert.equal(turn('还有什么吃的', 'normal', 2, context).text, '还有什么吃的');
    assert.equal(turn('还有什么吃的', 'normal', 1, '厨房和冰箱里都有苹果').text, '还有什么吃的');
});

test('问句不能当作删除授权', () => {
    assert.equal(turn('确认删除？', 'confirm', 1).kind, 'cancel');
});

const stockNotes = ['厨房有一袋方便面和六袋螺蛳粉。', '冰箱里有12盒牛奶', '护照在背包里'];
const propose = (s, index = -1, focus = '', rows = stockNotes) =>
    turn(s, 'normal', index < 0 ? 0 : 1, rows[index] ?? '', rows, index, focus);
for (const [request, index, expected] of [
    ['我刚吃了两袋螺蛳粉', 0, '厨房有一袋方便面和4袋螺蛳粉。'],
    ['螺丝粉吃掉了三袋', 0, '厨房有一袋方便面和3袋螺蛳粉。'],
    ['又买了2袋泡面', 0, '厨房有3袋方便面和六袋螺蛳粉。'],
    ['把螺蛳粉改成4袋', 0, '厨房有一袋方便面和4袋螺蛳粉。'],
    ['喝了十二盒牛奶', 1, '冰箱里有0盒牛奶'],
    ['牛奶补充了十一盒', 1, '冰箱里有23盒牛奶'],
    ['把这条改成护照放在抽屉里', 2, '护照放在抽屉里'],
    ['把护照的记录更新为护照在卧室', 2, '护照在卧室']
]) test('只预览修改 · ' + request, () => {
    const result = propose(request, index);
    assert.equal(result.kind, 'preview');
    assert.equal(result.index, index);
    assert.equal(result.text, expected);
});
for (const request of ['吃了七袋螺蛳粉','吃了两盒螺蛳粉','吃了2袋','吃了两袋饼干','吃了1.5袋螺蛳粉','吃了2袋螺蛳粉和1袋泡面','又买了10000袋泡面','又买了０袋泡面','吃了2袋螺蛳粉吗','明天准备买2袋泡面','没吃两袋螺蛳粉','不要吃两袋螺蛳粉']) {
    test('不生成错误修改 · ' + request, () => assert.notEqual(propose(request, 0).kind, 'preview'));
}
for (const [question, summary] of [
    ['螺蛳粉还有多少', '按记录，厨房螺蛳粉还剩6袋。'], ['厨房还剩几袋泡面？','按记录，厨房方便面还剩1袋。'],
    ['牛奶还剩多少盒了？', '按记录，冰箱牛奶还剩12盒。']
]) test('数量问答 · ' + question, () => assert.equal(plan(question, stockNotes.map(s => note(s)), now).summary, summary));

test('多物品上下文只调整刚才问过的物品，并可追问剩余量', () => {
    const q = plan('螺蛳粉还剩多少袋', stockNotes.map(s => note(s)), now);
    const change = propose('又吃了一袋', 0, q.focus);
    assert.equal(change.text, '厨房有一袋方便面和5袋螺蛳粉。');
    const followUp = propose('那还剩几袋？', 0, change.focus, [change.text]);
    assert.equal(plan(followUp.text, [note(change.text)], now).summary, '按记录，厨房螺蛳粉还剩5袋。');
});
test('同名库存按地点区分，无明确地点时不合计或修改', () => {
    const rows = ['厨房有2袋泡面', '办公室有5袋方便面'];
    assert.equal(propose('吃了一袋泡面', -1, '', rows).kind, 'hint');
    assert.equal(plan('泡面还剩多少', rows.map(s => note(s)), now).summary, undefined);
    assert.equal(propose('办公室的泡面吃了一袋', -1, '', rows).text, '办公室有4袋方便面');
});
test('旧记录中的数量、空格和标点独立处理', () => {
    const rows = ['厨房有 ２ 袋泡面，牛奶三盒。'];
    assert.equal(propose('喝了一盒牛奶', -1, '', rows).text, '厨房有 ２ 袋泡面，牛奶2盒。');
});
for (const [input, state, kind] of [
    ['确认修改', 'edit', 'apply'], ['确认更新。', 'edit','apply'], ['确认修改？','edit','cancel'],
    ['确认删除','edit','cancel'], ['确认修改','confirm','cancel'], ['确认修改','normal','help'],
    ['取消','edit','cancel'], ['别改了','edit','cancel'], ['撤销刚才的修改','normal','undo'],
    ['查看修改历史','normal','history'], ['结束对话','edit','end']
]) test('修改确认 · ' + state + input, () => assert.equal(turn(input, state, 1).kind, kind));

const facts = ['我把护照放在了书房抽屉里。', '妈妈的护照在红色背包里', '厨房有一袋方便面和六袋螺蛳粉。', '移动电源放在书桌上'];
for (const [input, kind, index] of [
    ['我的护照现在换到保险柜里了', 'preview', 0], ['护照在书房抽屉里', 'known', 0],
    ['妈妈的护照换到了卧室', 'preview', 1], ['爸爸的护照放在卧室', 'suggest'],
    ['记一下，护照换到卧室了', 'preview', 0], ['记一下，周五去公园', 'save'],
    ['充电宝收在蓝色背包里','preview',3], ['我的充电宝在书桌上','known',3],
    ['厨房有1袋泡面','known',2], ['厨房有四袋泡面','preview',2],
    ['冰箱里有三盒牛奶','suggest'], ['厨房里有两盒泡面','hint'],
    ['手机放在茶几上','suggest'], ['我把钥匙放到了玄关','suggest'],
    ['我把它放到了箱子里','hint'], ['护照在哪里','ask'], ['护照换到保险柜里了吗','ask'],
    ['我记得护照在抽屉里','ask'],['我的护照不在抽屉里','ask'],['护照应该在包里','ask'],
    ['帮我把护照放在门口','ask'], ['护照是不是放在书柜','ask'], ['厨房还有多少袋泡面','ask'],
    ['厨房有没有两袋泡面','ask'], ['今天有什么安排','ask'], ['厨房有几袋螺蛳粉','ask'],
    ['昨天厨房有三袋泡面','ask'], ['冰箱里有三盒牛奶？','ask'], ['你知道护照放在哪吗','ask']
]) test('自然陈述 · ' + input, () => {
    const result = propose(input,-1,'',facts);
    assert.equal(result.kind,kind);
    assert.equal(result.index,index);
});
for (const [input,state,kind] of [
    ['确认保存。','create','create'], ['确认 保存','create','create'], ['取消','create','cancel'],
    ['不确认保存','create','cancel'], ['确认保存？','create','cancel'], ['好的','create','cancel'],
    ['确认删除','create','cancel'], ['确认修改','create','cancel'], ['确认保存','edit','cancel'],
    ['确认保存','confirm','cancel'], ['确认保存','normal','help'], ['结束对话','create','end']
]) test('保存确认 · ' + state + input, () => assert.equal(turn(input,state,0).kind,kind));
test('明确指代时补回物品名称，不保存孤立的代词', () => {
    assert.equal(propose('我把它换到了保险柜里',0,'',facts).text,'护照放在保险柜里');
    assert.equal(propose('它移到书架上了',1,'',facts).text,'妈妈的护照放在书架上');
});
test('同名多条不能自动覆盖', () => {
    assert.equal(propose('护照在钱包里',-1,'',[...facts,'我的护照在抽屉里']).kind,'hint');
    assert.equal(propose('厨房有两袋泡面',-1,'',[...facts,'厨房还有五袋泡面']).kind,'hint');
});
test('补报库存只调整目标数字，保留原有计量单位和其余物品', () => {
    assert.equal(propose('厨房还剩两袋螺蛳粉',-1,'',facts).text,'厨房有一袋方便面和2袋螺蛳粉。');
    assert.equal(propose('厨房有十二袋泡面和三袋螺蛳粉',-1,'',facts).text,'厨房有12袋方便面和3袋螺蛳粉。');
    assert.equal(propose('厨房有一袋泡面和两袋饼干',-1,'',facts).kind,'hint');
});

test('我的护照与家人的护照分开查找', () => {
    const notes = facts.map(s => note(s));
    assert.deepEqual(Array.from(plan('我的护照在哪儿', notes, now).indices), [0]);
    assert.deepEqual(Array.from(plan('妈妈的护照在哪儿', notes, now).indices), [1]);
    assert.equal(propose('它现在在哪儿？', 0,'',facts).kind, 'repeat');
    assert.equal(propose('它现在在哪儿？', -1,'',facts).kind, 'hint');
    assert.equal(propose('护照在书房还是卧室', 0,'',facts).kind, 'ask');
    assert.equal(propose('现在护照在保险柜里', 0,'',facts).index, 0);
});

test('采购提取人物、日期、数量和地点，消耗不改写采购量', () => {
    const first = turn('今天媳妇又买了两提牛奶放冰箱了','normal',0,'',[],-1,'',now);
    assert.equal(first.kind,'suggest');
    assert.equal(first.text,'冰箱有2提牛奶\n最近补货：2026年12月15日媳妇买了两提牛奶');
    const rest = propose('喝了一提牛奶',-1,'',[first.text]);
    assert.equal(rest.text,first.text.replace('有2提','有1提'));
    const add = turn('妈妈买了三提牛奶，放进冰箱里了。','normal',0,'',[rest.text],-1,'',now);
    assert.equal(add.kind,'preview');
    assert.equal(add.text,'冰箱有4提牛奶\n最近补货：2026年12月15日妈妈买了三提牛奶');
    assert.equal(plan('牛奶还剩几提',[note(add.text)],now).summary,'按记录，冰箱牛奶还剩4提。');
    assert.deepEqual(Array.from(plan('今天妈妈买了什么',[note(add.text)],now).indices),[0]);
});
test('补货需要明确地点和唯一的同单位目标', () => {
    const input = '今天老婆买了三提牛奶放在冰箱里了';
    for (const rows of [['冰箱有3箱牛奶'],['冰箱有2提牛奶','冰箱有1提牛奶']]) assert.equal(propose(input,-1,'',rows).kind,'hint');
    for (const s of [input+'吗', '明天准备买三提牛奶放冰箱','没买两提牛奶放冰箱']) assert.ok(!['preview','suggest'].includes(propose(s).kind));
});
test('按自然日汇总本周和最近七天，并按主题限定原文', () => {
    const rows = [note('厨房有三袋螺蛳粉'),note('护照放在书房',24),note('明天跟小王开会',150),note('上周的记录',155)];
    const week = plan('帮我总结一下最近一周的记录',rows,now);
    assert.deepEqual(Array.from(week.indices),[0,1,2]);
    assert.match(week.summary,/库存1条、物品位置1条、日程1条/);
    assert.deepEqual(Array.from(plan('总结本周',rows,now).indices),[0,1]);
    assert.deepEqual(Array.from(plan('汇总昨天的记录',rows,now).indices),[1]);
    assert.deepEqual(Array.from(plan('总结最近一周的库存',rows,now).indices),[0]);
    assert.deepEqual(Array.from(plan('概括今天的会议',rows,now).indices),[]);
});
test('日程陈述先确认，疑问和否定不写入', () => {
    assert.equal(propose('明天下午三点跟小王开会').kind,'suggest');
    assert.equal(propose('明天去看牙吗').kind,'ask');
    assert.equal(propose('明天不去看牙').kind,'ask');
});

const insights = vm.runInNewContext(source + '\nmemoryInsights');
test('只提示同一物品位置不同或同地余量不一致的记录', () => {
    const rows = ['护照在书房抽屉里','妈妈的护照在书包里','我的护照放在背包里',
        '厨房有两袋泡面','厨房有3袋方便面','办公室有三袋方便面','待购：两袋泡面','明天找小王开会'];
    const info = insights(rows);
    assert.deepEqual(Array.from(info.conflicts), [0,2,3,4]);
    assert.deepEqual(Array.from(info.categories), ['物品位置','物品位置','物品位置','库存','库存','库存','购物清单','日程']);
    assert.deepEqual(Array.from(insights(['厨房有两袋泡面','厨房有2袋方便面']).conflicts),[]);
});
test('合并厨房的食物，忽略购物清单和其他类别，不重复相加', () => {
    const rows = ['厨房还有一袋方便面和5袋螺蛳粉','厨房有两包饼干和3瓶可乐','厨房有1袋泡面','待购：厨房有2包饼干'];
    const answer = plan('厨房还有什么吃的',rows.map(s=>note(s)),now);
    assert.deepEqual(Array.from(answer.indices),[0,1,2]);
    assert.equal(answer.summary,'按3条记录，厨房相关内容有方便面1袋、螺蛳粉5袋、饼干2包。');
    const mismatch = plan('厨房有哪些主食',[note(rows[0]),note('厨房有2袋泡面')],now);
    assert.match(mismatch.summary,/数量不一致/);
});
test('连续对话购物清单需确认，不影响库存', () => {
    const records = ['待购：鸡蛋','已购：牛奶','冰箱有2盒牛奶'];
    for (const q of ['把牛奶加入购物清单','购物清单添加牛奶','加入购物清单，牛奶']) {
        const action = propose(q,-1,'',records);
        assert.equal(action.kind,'suggest'); assert.equal(action.text,'待购：牛奶');
    }
    assert.equal(propose('把鸡蛋加到购物清单',-1,'',records).kind,'known');
    for (const q of ['购物清单里有什么','我还要买什么','还有什么没买']) {
        assert.equal(propose(q,-1,'',records).kind,'ask');
        assert.equal(plan(q,records.map(s=>note(s)),now).summary,'待购1项，鸡蛋。');
        assert.equal(plan(q,[],now).summary,'购物清单里没有待购项。');
    }
    assert.equal(propose('喝了一盒牛奶',-1,'',['待购：2盒牛奶']).kind,'hint');
});

test('零库存不列入食物，具体余量仍可查询', () => {
    const rows = [note('厨房还有0袋方便面和5袋螺蛳粉')];
    assert.doesNotMatch(plan('厨房还有什么吃的',rows,now).summary,/方便面/);
    assert.match(plan('方便面还有几袋',rows,now).summary,/0袋/);
    assert.match(plan('厨房还有什么吃的',[note('厨房有零袋方便面')],now).summary,/零/);
});
test('跨地点寻找有余量的食材并排除非家庭库存', () => {
    const rows = ['厨房有零袋泡面和5袋螺蛳粉','冰箱有三个鸡蛋和两根火腿肠','办公室有一盒饼干','待购：厨房有两包薯片'].map(s=>note(s));
    const answer = plan('我饿了，家里有啥能凑合吃一顿的',rows,now);
    assert.deepEqual(Array.from(answer.indices),[0,1]);
    assert.match(answer.summary,/螺蛳粉5袋.*鸡蛋3个.*火腿肠2根/);
    assert.doesNotMatch(answer.summary,/泡面|办公室|薯片/);
    assert.equal(plan('火腿肠还剩几根',rows,now).summary,'按记录，冰箱火腿肠还剩2根。');
    assert.equal(propose('吃了一根火腿肠',-1,'',rows.map(r=>r.text)).text,'冰箱有三个鸡蛋和1根火腿肠');
});
test('只改日程文字不会改变明天的含义，最近更新仍按编辑时间', () => {
    const rows = [{text:'明天上午九点去看牙',time:now,eventBase:note('',24).time}];
    assert.deepEqual(Array.from(plan('今天有什么安排',rows,now).indices),[0]);
    assert.deepEqual(Array.from(plan('明天有什么安排',rows,now).indices),[]);
    assert.deepEqual(Array.from(plan('汇总今天的记录',rows,now).indices),[0]);
});

test('一次消耗多项，逐步扣减，同一条记录只写一次', () => {
    const rows = ['冰箱有三个鸡蛋和两根火腿肠','冰箱有两瓶牛奶'];
    const result = propose('喝了一瓶牛奶，吃了一个鸡蛋，吃了一根火腿肠',-1,'',rows);
    assert.equal(result.kind,'batch');
    assert.equal(result.changes.length,2);
    assert.equal(result.changes[0].text,'冰箱有1瓶牛奶');
    assert.equal(result.changes[1].text,'冰箱有2个鸡蛋和1根火腿肠');
    assert.equal(propose('吃了一个鸡蛋和一根火腿肠',-1,'',rows).changes[0].text,'冰箱有2个鸡蛋和1根火腿肠');
    assert.equal(propose('拿了一个鸡蛋和一瓶牛奶',-1,'',rows).changes.length,2);
    assert.equal(propose('喝了一瓶牛奶，吃了六个鸡蛋',-1,'',rows).kind,'hint');
    assert.equal(propose('喝了一瓶牛奶，吃了一袋鸡蛋',-1,'',rows).kind,'hint');
});
test('拆分不同地点和日程，整批确认与其他确认隔离', () => {
    const result = propose('今天老婆买了两箱牛奶放冰箱了，另外买了五斤苹果放在餐桌上，明天下午三点我要去医院复查',-1,'',[]);
    assert.equal(result.kind,'batch');
    assert.equal(result.changes.length,3);
    assert.ok(result.changes.every(c=>c.index===-1));
    for(const reply of ['确认','确认删除','确认修改','确认全部？','取消']) assert.equal(turn(reply,'batch',0).kind,'cancel');
    assert.equal(turn('确认全部。','batch',0).kind,'commitBatch');
    assert.notEqual(turn('确认全部','normal',0).kind,'commitBatch');
});

test('语音自然停顿不拆散同地点库存，日程可沿用日期', () => {
    assert.equal(propose('厨房有一袋方便面，五袋螺蛳粉',-1,'',[]).kind,'suggest');
    assert.equal(propose('厨房里有三个鸡蛋，五根火腿肠',-1,'',[]).kind,'suggest');
    assert.equal(propose('明天上午开会，下午看牙',-1,'',[]).changes[1].text,'明天下午看牙');
});
test('预览时纠正消耗，按原来库存算，其他扣减保持不变', () => {
    const correct = vm.runInNewContext(source + '\ncorrectConsumption');
    const before = ['冰箱有三个鸡蛋和两根火腿肠','厨房有两袋泡面'];
    const pending = ['冰箱有2个鸡蛋和1根火腿肠','厨房有两袋泡面'];
    assert.equal(correct('鸡蛋用了两个',before,pending).text,'冰箱有1个鸡蛋和1根火腿肠');
    for (const q of ['吃了一个鸡蛋吗','鸡蛋用了四个','又吃了一个鸡蛋','吃了一袋泡面','没吃鸡蛋','确认全部']) assert.equal(correct(q,before,pending),null);
});
