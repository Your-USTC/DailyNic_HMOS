
/**
 * --- 功能页链接表 ---
 */

export interface LinkAddress {
  url: string | Resource;
  subtitle?: string;
  notUrl?: boolean;
}

export interface MultiLink {
  title: ResourceStr;
  url: LinkAddress[];
  icon: ResourceStr;
  themeIcon?: Resource;
  /** 拼音（供首页搜索匹配），可填全拼、首字母等多种形式，如 ['jiaowuxitong', 'jwxt']；暂不考虑补充 */
  pinyin?: string[];
  /** 别名（供首页搜索匹配），可填多个，如 ['选课'] */
  alias?: string[];
}

export interface SimpleLink {
  title: ResourceStr;
  url: string | Resource;
}

export interface LinkSet {
  title: ResourceStr;
  set: MultiLink[];
}

export const LINK: LinkSet[] = [
  // 课程学习
  { title: '\udb82\udcbf 课程学习', set: [
    { title: $r('app.string.JiaoWuXiTong'), url: [{ url: 'https://jw.ustc.edu.cn' }], icon: $r('app.media.JiaoWuXiTong'), themeIcon: $r('app.media.theme_JiaoWuXiTong'), alias: ['教务处', '选课', '辅修', '转专业'] },
    { title: $r('app.string.KeChengBiao'), url: [{ url: 'https://jw.ustc.edu.cn/for-std/course-table' }], icon: $r('app.media.KeChengBiao'), themeIcon: $r('app.media.theme_KeChengBiao'), alias: ['课表'] },
    { title: $r('app.string.KaoShiXinXi'), url: [{ url: 'https://jw.ustc.edu.cn/for-std/exam-arrange' }], icon: $r('app.media.KaoShiXinXi'), themeIcon: $r('app.media.theme_KaoShiXinXi') },
    { title: $r('app.string.NiDeChengJi'), url: [{ url: 'https://jw.ustc.edu.cn/for-std/grade/sheet' }], icon: $r('app.media.WoDeChengJi'), themeIcon: $r('app.media.theme_WoDeChengJi'), alias: ['分数', 'GPA', '绩点'] },
    { title: $r('app.string.bbJiaoXuePingTai'), url: [{ url: 'https://www.bb.ustc.edu.cn' }], icon: $r('app.media.bbJiaoXuePingTai'), themeIcon: $r('app.media.theme_bbJiaoXuePingTai') },
    { title: $r('app.string.HanHaiJiaoXueWang'), url: [{ url: 'http://course.ustc.edu.cn/portal' }], icon: $r('app.media.HanHaiJiaoXueWang'), themeIcon: $r('app.media.theme_HanHaiJiaoXueWang') },
    { title: $r('app.string.GongGongChaXun'), url: [
      { url: 'https://catalog.ustc.edu.cn/query/classroom', subtitle: '教室使用情况查询' },
      { url: 'https://catalog.ustc.edu.cn/query/lesson', subtitle: '全校开课查询' },
      { url: 'https://catalog.ustc.edu.cn/query/exam', subtitle: '全校考试查询' },
      { url: 'https://catalog.ustc.edu.cn/plan', subtitle: '培养方案查询'},
      { url: 'https://catalog.ustc.edu.cn/query/substitute', subtitle: '替代课程查询' }],
      icon: $r('app.media.GongGongChaXun'), themeIcon: $r('app.media.theme_GongGongChaXun'), alias: ['教室查询'] },
    { title: $r('app.string.TuShuGuan'), url: [{ url: 'https://lib.ustc.edu.cn' }], icon: $r('app.media.TuShuGuan'), themeIcon: $r('app.media.theme_TuShuGuan'), alias: ['借书', '还书'] },
    { title: $r('app.string.XueXiKongJian'), icon: $r('app.media.XueXiKongJian'), themeIcon: $r('app.media.theme_XueXiKongJian'), url: [
      { url: 'Reserve', subtitle: '西图研讨室（原生）', notUrl: true },
      { url: 'https://ic.lib.ustc.edu.cn/mobile.html#/ic/homePage', subtitle: '西图研讨室' },
      { url: 'https://roombooking.cmet.ustc.edu.cn/artscenter/booking/#/croom', subtitle: '中区艺术教学中心' },
      { url: 'https://ipb.ustc.edu.cn/main.htm', subtitle: '中区创新实践基地' },
      { url: 'https://hs.lib.ustc.edu.cn/appointment/mobAppointment#/appointment', subtitle: '高新区研讨室' },
      { url: 'https://roombooking.cmet.ustc.edu.cn/protal/wechat/index.html', subtitle: '外语教学中心预约' },
      { url: 'https://roombooking.cmet.ustc.edu.cn/#/sroom', subtitle: '中区青年之家' }]},
    { title: $r('app.string.DaWuShiYan'), icon: $r('app.media.DaWuShiYanYuYue'), themeIcon: $r('app.media.theme_DaWuShiYanYuYue'), url: [
      { url: 'https://pems.ustc.edu.cn', subtitle: '大物实验预约系统' },
      { url: 'https://phytools.xef2.top', subtitle: 'PhyTools by XeF2' },
      { url: 'https://dawu.feixu.site', subtitle: '大雾实验工具 by 飞旭' },
      { url: 'https://dwsy.wsw.wiki', subtitle: '大物实验工具站 by 五水' },
      { url: 'https://temp-dwsy.wsw.wiki', subtitle: '数据分析辅助工具 by 五水' }]},
    { title: $r('app.string.KeChengZiLiao'), icon: $r('app.media.KeChengZiLiao'), themeIcon: $r('app.media.theme_KeChengZiLiao'), url: [
      { url: 'https://share.feixu.site', subtitle: '我的科大' },
      { url: 'https://share.ustcer.top', subtitle: 'Share USTC' },
      { url: 'https://ustc-resource.github.io/USTC-Course', subtitle: 'USTC-Course' },
      { url: 'https://twinjades.github.io/USTC_Study_Materials_Navigation', subtitle: '也西书架' },
      { url: 'https://ustcmathexam.github.io', subtitle: '数学' },
      { url: 'https://ustcphyexam.github.io', subtitle: '物理' },
      { url: 'https://github.com/ustcwpz/USTC-CS-Courses-Resource', subtitle: '计算机' }],
      alias: ['考试真题', '往年资料']
    },
    { title: $r('app.string.PingKeSheQu'), url: [{ url: 'https://icourse.club' }], icon: $r('app.media.PingKeSheQu'), themeIcon: $r('app.media.theme_PingKeSheQu') },
    { title: $r('app.string.ZhuJiaoXiTong'), url: [{ url: 'https://tam.cmet.ustc.edu.cn' }], icon: $r('app.media.ZhuJiaoXiTong'), themeIcon: $r('app.media.theme_ZhuJiaoXiTong') },
    { title: $r('app.string.WoKeXueShe'), url: [{ url: 'https://ot.ustc.edu.cn' }], icon: $r('app.media.WoKeXueShe'), themeIcon: $r('app.media.theme_WoKeXueShe') },
    { title: $r('app.string.KeChengPingTai'), icon: $r('app.media.KeChengPingTai'), themeIcon: $r('app.media.theme_KeChengPingTai'), url: [
      { url: 'https://onlineweb.zhihuishu.com', subtitle: '智慧树' },
      { url: 'https://i.chaoxing.com', subtitle: '学习通' },
      { url: 'https://www.icourse163.org/university/USTC#/c', subtitle: '慕课' },
      { url: 'https://wsdx.ustc.edu.cn', subtitle: '网上党校' }]},
    { title: $r('app.string.JiKaoZiCe'), icon: $r('app.media.JiKaoZiCe'), themeIcon: $r('app.media.theme_JiKaoZiCe'), url: [
      { url: 'MockPracticeList', subtitle: '本地答题', notUrl: true },
      { url: 'https://ti.u5tc.cn/', subtitle: 'vitx 答题' },
      { url: 'https://quiz-stack.enthusjast.cc/', subtitle: 'Quiz Stack' }],
      alias: ['史纲', '思政', '习概']
    },
    { title: $r('app.string.JiSuanGongJu'), icon: $r('app.media.JiSuanGongJu'), themeIcon: $r('app.media.theme_JiSuanGongJu'), url: [
      { url: 'https://wolframalpha.com', subtitle: 'Wolfram Alpha' },
      { url: 'https://www.desmos.com/?lang=zh-CN', subtitle: 'Desmos' },
      { url: 'https://www.geogebra.org/calculator', subtitle: 'GeoGebra 计算器套件'}]}
  ]},
  // 网络资源
  { title: '\udb81\uddf1 网络资源', set: [
    { title: $r('app.string.KeDaYouXiang'), url: [{ url: 'http://mail.ustc.edu.cn' }], icon: $r('app.media.KeDaYouXiang'), themeIcon: $r('app.media.theme_KeDaYouXiang') },
    { title: $r('app.string.KeDaYunPan'), url: [{ url: 'https://pan.ustc.edu.cn/login?redirect=/home/index' }], icon: $r('app.media.KeDaYunPan'), themeIcon: $r('app.media.theme_KeDaYunPan') },
    { title: $r('app.string.KeDaVPN'), url: [{ url: 'https://wvpn.ustc.edu.cn' }], icon: $r('app.media.KeDaVPN'), themeIcon: $r('app.media.theme_KeDaVPN') },
    { title: $r('app.string.WenDangXieZuo'), url: [{ url: 'https://latex.ustc.edu.cn' }], icon: $r('app.media.WenDangXieZuo'), themeIcon: $r('app.media.theme_WenDangXieZuo') },
    { title: $r('app.string.KeDaOJ'), url: [{ url: 'https://oj.ustc.edu.cn' }], icon: $r('app.media.KeDaOJ'), themeIcon: $r('app.media.theme_KeDaOJ') },
    { title: $r('app.string.JiYuanKeYanPingTai'), url: [{ url: 'https://cscourse.ustc.edu.cn' }], icon: $r('app.media.JiYuanKeYanPingTai'), themeIcon: $r('app.media.theme_JiYuanKeYanPingTai'), alias: ['程设'] },
    { title: $r('app.string.Gitlab'), url: [{ url: 'https://git.ustc.edu.cn'}], icon: $r('app.media.GitLab'), themeIcon: $r('app.media.theme_GitLab'), alias: ['GitHub'] },
    { title: $r('app.string.Vlab'), url: [{ url: 'https://vlab.ustc.edu.cn' }], icon: $r('app.media.VlabShiYanZhongXin'), themeIcon: $r('app.media.theme_VlabShiYanZhongXin') },
    { title: $r('app.string.CiYuanJiHua'), icon: $r('app.media.CiYuanJiHua'), themeIcon: $r('app.media.theme_CiYuanJiHua'), url: [
      { url: 'https://llm.ustc.edu.cn/api/auth/oauth/login', subtitle: '词元计划' },
      { url: 'http://id.ustc.edu.cn/tokenworks/credits', subtitle: '共享额度领取' }], alias: ['api'] },
    { title: $r('app.string.107'), icon: $r('app.media.107'), themeIcon: $r('app.media.theme_107'), url: [
      { url: 'https://next.107.ustc.edu.cn', subtitle: '新版网站' },
      { url: 'https://107.ustc.edu.cn', subtitle: '旧版网站' }]},
    { title: $r('app.string.LUG'), url: [{ url: 'https://lug.ustc.edu.cn' }], icon: $r('app.media.LUG'), themeIcon: $r('app.media.theme_LUG') },
    { title: $r('app.string.WangLuoTong'), url: [{ url: 'https://zczx.ustc.edu.cn' }], icon: $r('app.media.WangLuoTong'), themeIcon: $r('app.media.theme_WangLuoTong') },
    { title: $r('app.string.YiKaTong'), url: [{ url: 'https://ecard.ustc.edu.cn' }], icon: $r('app.media.YiKaTong'), themeIcon: $r('app.media.theme_YiKaTong'), alias: ['校园卡'] },
    { title: $r('app.string.ZhengBanRuanJian'), url: [{ url: 'https://software.ustc.edu.cn' }], icon: $r('app.media.ZhengBanRuanJian'), themeIcon: $r('app.media.theme_ZhengBanRuanJian') },
    { title: $r('app.string.KaiYuanJingXiang'), url: [{ url: 'https://mirrors.ustc.edu.cn' }], icon: $r('app.media.KaiYuanJingXiang'), themeIcon: $r('app.media.theme_KaiYuanJingXiang') }
  ]},
  // 办事服务
  { title: '\udb81\ude60 办事服务', set: [
    { title: $r('app.string.JiaoShiChaXun'), url: [{ url: $rawfile('BuildingQuery.html') }], icon: $r('app.media.JiaoShiChaXun'), themeIcon: $r('app.media.theme_JiaoShiChaXun') },
    { title: $r('app.string.ZhiHuiMenHu'), url: [{ url: 'http://i.ustc.edu.cn' }], icon: $r('app.media.ZhiHuiMenHu'), themeIcon: $r('app.media.theme_ZhiHuiMenHu') },
    { title: $r('app.string.QingChunKeDa'), icon: $r('app.media.QingChunKeDa'), themeIcon: $r('app.media.theme_QingChunKeDa'), url: [
      { url: 'https://id.ustc.edu.cn/cas/login?service=https:%2F%2Fyoung.ustc.edu.cn%2Flogin%2Fustc-h5-product%2Fpages%2Flogtransit%2Flogtransit', subtitle: '青春科大'},
      { url: 'https://young.ustc.edu.cn/login', subtitle: '青春科大(PC)' }],
      alias: ['二课']
    },
    { title: $r('app.string.BenKeKeYanShiJian'), url: [{ url: 'https://rstar.ustc.edu.cn' }], icon: $r('app.media.rstar'), themeIcon: $r('app.media.theme_rstar'),
      alias: ['科社', 'Rstar', 'R星']
    },
    { title: $r('app.string.JiaoWuChu'), url: [{ url: 'https://teach.ustc.edu.cn' }], icon: $r('app.media.JiaoWuChu'), themeIcon: $r('app.media.theme_JiaoWuChu') },
    { title: $r('app.string.LianXiFangShi'), icon: $r('app.media.LianXiFangShi'), themeIcon: $r('app.media.theme_LianXiFangShi'), url: [
      { url: 'https://www.teach.ustc.edu.cn/service/svc-student/4427.html', subtitle: '本科生教学秘书' },
      { url: 'https://gradschool.ustc.edu.cn/column/161', subtitle: '研究生教学秘书' },
      { url: 'https://employment.ustc.edu.cn/cn/recruitment/uploadfile/P0327/635658093947187004.pdf', subtitle: '学校常用联系方式' }],
      alias: ['教秘']
    },
    { title: $r('app.string.QinYouRuXiao'), url: [{ url: 'https://passport.ustc.edu.cn/login?service=http%3A%2F%2Fbwcqyrx.ustc.edu.cn%2Fweixin%2Fvalidate' }],
      icon: $r('app.media.QinYouRuXiao'), themeIcon: $r('app.media.theme_QinYouRuXiao'), alias: ['预约进校'] },
    { title: $r('app.string.GuoJiJiaoLiu'), url: [{ url: 'https://vista.ustc.edu.cn' }], icon: $r('app.media.GuoJiJiaoLiu'), themeIcon: $r('app.media.theme_GuoJiJiaoLiu'), alias: ['出国', '暑研', '留学'] },
    { title: $r('app.string.LiFanXiaoDengJi'), url: [{ url: 'https://lfxdj.ustc.edu.cn' }], icon: $r('app.media.LiFanXiaoDengJi'), themeIcon: $r('app.media.theme_LiFanXiaoDengJi') },
    { title: $r('app.string.XueGongYiTiHua'), icon: $r('app.media.XueGongYiTiHua'), themeIcon: $r('app.media.theme_XueGongYiTiHua'), url: [
      { url: 'https://xg.ustc.edu.cn', subtitle: '新版网站' },
      { url: 'https://xgyth.ustc.edu.cn', subtitle: '旧版网站' }]},
    { title: $r('app.string.YuanXiZhuanYe'), url: [{ url: 'https://www.teach.ustc.edu.cn/education/239.html' }], icon: $r('app.media.YuanXiZhuanYe'), themeIcon: $r('app.media.theme_YuanXiZhuanYe') },
    { title: $r('app.string.DianZiQianShu'), url: [{ url: 'https://esign.ustc.edu.cn' }], icon: $r('app.media.esign'), themeIcon: $r('app.media.theme_esign'), alias: ['签字'] }
  ]},
  // 校园生活
  { title: '\udb82\udc0d 校园生活', set: [
    { title: '体测系统', icon: $r('app.media.TiCeXiTong'), themeIcon: $r('app.media.theme_TiCeXiTong'), url: [
      { url: 'http://id.ustc.edu.cn/cas/oauth2.0/authorize?response_type=code&client_id=ZHTZCSXT&redirect_uri=https%3A%2F%2Ftc.ustc.edu.cn%2Fsunshine%2Flogin%2Fustc%2FloginRedirect', subtitle: '阳光跑' },
      { url: 'http://id.ustc.edu.cn/cas/oauth2.0/authorize?response_type=code&client_id=ZHTZCSXT&redirect_uri=https%3A%2F%2Ftc.ustc.edu.cn%2Ffitness%2Flogin%2Fustc%2FloginRedirect', subtitle: '体测' }],
      alias: ['校园跑', '月光走', '体育', '跑步']
    },
    { title: $r('app.string.XiaoYuanBanChe'), url: [{ url: 'https://weixine.ustc.edu.cn/ustcqy/mobile/busTimetable_gov' }], icon: $r('app.media.XiaoYuanBanChe'), themeIcon: $r('app.media.theme_XiaoYuanBanChe'), alias: ['校车'] },
    { title: $r('app.string.QunLiaoHuiZong'), icon: $r('app.media.QunLiaoHuiZong'), themeIcon: $r('app.media.theme_QunLiaoHuiZong'), url: [
      { url: 'https://docs.qq.com/sheet/DZHZ0b2lVZmFMenFw', subtitle: '科大各类群汇总'},
      { url: 'https://ustcgroup.pages.dev/', subtitle: '群聊信息汇总 by XeF2'}]},
    { title: $r('app.string.YingJuGouPiao'), url: [{ url: "https://ghticket.ustc.edu.cn" }], icon: $r('app.media.YingJuGouPiao'), themeIcon: $r('app.media.theme_YingJuGouPiao'), alias: ['票务'] },
    { title: $r('app.string.BaoXiuDaTing'), url: [{ url: 'https://xsfw.ustc.edu.cn' }], icon: $r('app.media.BaoXiuDaTing'), themeIcon: $r('app.media.theme_BaoXiuDaTing') },
    { title: $r('app.string.XiaoYiYuan'), url: [{ url: 'https://hospital.ustc.edu.cn/main.htm' }], icon: $r('app.media.XiaoYiYuan'), themeIcon: $r('app.media.theme_XiaoYiYuan') },
    { title: $r('app.string.HuaZhuShangLv'), url: [{ url: 'https://i.ustc.edu.cn/page/mobile/huazhu' }], icon: $r('app.media.HuaZhuShangLv'), themeIcon: $r('app.media.theme_HuaZhuShangLv'), alias: ['酒店', '宾馆', '旅游住宿'] },
    { title: $r('app.string.XiaoYuanDiTu'), icon: $r('app.media.XiaoYuanDiTu'), themeIcon: $r('app.media.theme_XiaoYuanDiTu'), url: [
      { url: 'https://map.ustc.edu.cn/m', subtitle: '二维地图' },
      { url: 'https://vr.shouxi360.com/c/vyS6HSJjeej.html', subtitle: '全景地图' }]},
    { title: $r('app.string.XueShengYiBao'), url: [{ url: 'https://xsybxt.ustc.edu.cn' }], icon: $r('app.media.XueShengYiBao'), themeIcon: $r('app.media.theme_XueShengYiBao') },
    { title: $r('app.string.Nan7JiShi'), url: [{ url: 'https://nan7market.com' }], icon: $r('app.media.Nan7JiShi'), themeIcon: $r('app.media.theme_Nan7JiShi'), alias: ['跳蚤市场', '二手市场'] },
    { title: $r('app.string.Nan7LunTan'), url: [{ url: 'https://ustcforum.com' }], icon: $r('app.media.Nan7LunTan'), themeIcon: $r('app.media.theme_Nan7LunTan') },
    { title: $r('app.string.YingXinWang'), url: [{ url: 'http://welcome.ustc.edu.cn' }], icon: $r('app.media.YingXinWang'), themeIcon: $r('app.media.theme_YingXinWang') },
    { title: $r('app.string.QQYanZheng'), icon: $r('app.media.QQYanZheng'), themeIcon: $r('app.media.theme_QQYanZheng'), url: [
      { url: 'https://qq.ustc.edu', subtitle: '新版网站' },
      { url: 'https://qq.ustc.life', subtitle: '旧版网站' }]}
/*  { title: "小游戏", icon: $r('app.media.default_function_icon'), url: [
      { url: $rawfile('snake.html'), subtitle: "贪吃蛇" },
      { url: $rawfile('minesweeper.html'), subtitle: "扫雷" }]}
*/
  ]}
]
