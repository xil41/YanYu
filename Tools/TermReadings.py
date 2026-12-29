"""Resolve common polyphones when constructing the two abbreviation indexes.
A character's default reading is not necessarily its reading in a compound.
"""
import re

# Apply literal fragments inside complete dictionary words. This does not
# change the base full-spelling graph, nor the readings of standalone Hanzi.
pairs = {
    "银行":"yin hang", "行业":"hang ye", "行长":"hang zhang", "出行":"chu xing",
    "行程":"xing cheng", "地铁":"di tie", "地点":"di dian", "地方":"di fang",
    "地址":"di zhi", "地下":"di xia", "地面":"di mian", "目的":"mu di",
    "地板":"di ban", "基地":"ji di", "扫地":"sao di", "拖地":"tuo di",
    "重庆":"chong qing", "长沙":"chang sha", "厦门":"xia men", "佛山":"fo shan",
    "东莞":"dong guan", "家长":"jia zhang", "校长":"xiao zhang", "长大":"zhang da",
    "便宜":"pian yi", "了解":"liao jie", "着急":"zhao ji", "睡着":"shui zhao",
    "不着":"bu zhao", "睡觉":"shui jiao", "出差":"chu chai", "协调":"xie tiao",
    "调休":"tiao xiu", "调整":"tiao zheng", "调节":"tiao jie", "得先":"dei xian",
    "音乐":"yin yue", "乐器":"yue qi", "快乐":"kuai le", "重量":"zhong liang",
    "重新":"chong xin", "重复":"chong fu", "还钱":"huan qian", "归还":"gui huan",
    "觉察":"jue cha", "觉得":"jue de", "还没":"hai mei", "便捷":"bian jie",
    "还要":"hai yao", "单独":"dan du", "空调":"kong tiao", "空闲":"kong xian",
    "长时间":"chang shi jian", "长途":"chang tu", "时间":"shi jian", "房间":"fang jian"
}
assert all(len(k)==len(v.split()) for k,v in pairs.items())
matching=re.compile('(?=('+'|'.join(sorted(pairs,key=len,reverse=True))+'))')
def resolve(word,values):
    result=list(values)
    for m in matching.finditer(word):
        i=m.start()
        result[i:i+len(m[1])]=pairs[m[1]].split()
    return result
