-- ios_t9_punct.lua
-- 还原原生 iOS 26 中文九宫格（T9）完整交互体验：
--   1. 「1 键（,｡?!）原生标点」：
--      - 打字中（纯 2~9/a~z/' 编码）按 1 键：直接把当前首选词上屏，并立刻进入 1 键标点候选（， + 。？！……～#：、“”《》）
--      - 处于 1 键标点候选态（input == "1"）时：
--        * 直接按 2~9 / a~z 继续打字：自动上屏首选「，」，并无缝开始拼下一个词（无需先点逗号）
--        * 再次按 1 键：自动上屏第一个「，」，并开启下一个标点候选
--        * 按确认（Return）：直接上屏「，」（防止方案把 Return 映射为 Shift+Return 导致上屏数字 1）
--        * 点击候选栏的 。/？/！ 等符号：直接替换当前内嵌的「，」并上屏（不会出现「，。」）
--   2. 「选拼音」键（由皮肤在打字态发送 Tab 触发）：
--      - 逐个循环切换当前未确认 T9 数字串对应的候选拼音音节（最长匹配优先 + 字母序，如 748 → qiu → shu → pi → qi → ri → si → p → q → r → s）
--      - 自动保留已确认的字词，并在必要处插入分词符 ' 防止与后续数字粘连
--   3. 仅在中文模式下、且非 / ` R V N U = 等特殊引导前缀时生效，零干扰万象其他功能。

local kRejected = 0
local kAccepted = 1
local kNoop = 2

-- T9 字母到数字键映射
local CHAR_TO_T9 = {
  a="2", b="2", c="2",
  d="3", e="3", f="3",
  g="4", h="4", i="4",
  j="5", k="5", l="5",
  m="6", n="6", o="6",
  p="7", q="7", r="7", s="7",
  t="8", u="8", v="8",
  w="9", x="9", y="9", z="9",
}

-- 完整标准普通话拼音音节 + 单字母声母表（与万象/雾凇九键 speller 一致，含 lv/nv/lve/nve）
local RAW_SYLLABLES = table.concat({
  "a ai an ang ao",
  "ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu",
  "ca cai can cang cao ce cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo",
  "da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo",
  "e ei en eng er",
  "fa fan fang fei fen feng fo fou fu",
  "ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo",
  "ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo",
  "ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun",
  "ka kai kan kang kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo",
  "la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lun luo lv lve",
  "ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu",
  "na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nun nuo nv nve",
  "o ou",
  "pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu",
  "qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun",
  "ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo",
  "sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui sun suo",
  "ta tai tan tang tao te tei teng ti tian tiao tie ting tong tou tu tuan tui tun tuo",
  "wa wai wan wang wei wen weng wo wu",
  "xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun",
  "ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun",
  "za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo",
  "b c d f g h j k l m n p q r s t w x y z",
}, " ")

-- 预构建 T9 数字串 -> 候选拼音列表（按字母序）
local T9_DICT = {}
do
  local seen = {}
  for syl in RAW_SYLLABLES:gmatch("%S+") do
    if not seen[syl] then
      seen[syl] = true
      local buf = {}
      for i = 1, #syl do
        buf[i] = CHAR_TO_T9[syl:sub(i, i)] or ""
      end
      local key = table.concat(buf)
      if key ~= "" then
        local list = T9_DICT[key]
        if not list then
          list = {}
          T9_DICT[key] = list
        end
        list[#list + 1] = syl
      end
    end
  end
  for _, list in pairs(T9_DICT) do
    table.sort(list)
  end
end

local function build_pinyin_candidates(digits)
  local res = {}
  local max_len = math.min(6, #digits)
  for len = max_len, 1, -1 do
    local sub = digits:sub(1, len)
    local list = T9_DICT[sub]
    if list then
      for i = 1, #list do
        res[#res + 1] = list[i]
      end
    end
  end
  return res
end

local function compose_cycled_input(state, py)
  local head = state.confirmed_prefix .. state.before_digits
  if head:match("[a-z]$") then
    head = head .. "'"
  end
  local rem = state.digits:sub(#py + 1)
  local tail = rem .. state.after_digits
  if tail ~= "" and tail:sub(1, 1) ~= "'" then
    tail = "'" .. tail
  end
  return head .. py .. tail
end

local function commit_current(ctx)
  if ctx:has_menu() then
    ctx:confirm_current_selection()
  end
  ctx:commit()
end

local M = {}

function M.func(key, env)
  if key:release() or key:ctrl() or key:alt() or key:super() then
    return kNoop
  end

  local ctx = env.engine.context
  if not ctx or ctx:get_option("ascii_mode") then
    env.py_cycle = nil
    return kNoop
  end

  local input = ctx.input or ""
  local repr = key:repr()

  -- 场景 0：打字态按「选拼音」（皮肤发送 Tab），逐个切换下一个候选拼音音节
  if repr == "Tab" and ctx:is_composing() then
    local st = env.py_cycle
    if st and st.expected_input == input and #st.candidates > 0 then
      st.idx = (st.idx % #st.candidates) + 1
      local new_input = compose_cycled_input(st, st.candidates[st.idx])
      st.expected_input = new_input
      ctx.input = new_input
      return kAccepted
    end

    -- 获取已确认位置，仅针对未确认部分中的第一段 T9 数字串循环选拼音
    local confirmed_pos = 0
    local comp = ctx.composition
    if comp and not comp:empty() then
      local ok, pos = pcall(function()
        return comp:toSegmentation():get_confirmed_position()
      end)
      if ok and type(pos) == "number" and pos > 0 then
        confirmed_pos = pos
      else
        local seg = comp:back()
        if seg and seg.start and seg.start > 0 then
          confirmed_pos = seg.start
        end
      end
    end

    local confirmed_prefix = input:sub(1, confirmed_pos)
    local unconfirmed = input:sub(confirmed_pos + 1)
    if unconfirmed:match("^[2-9a-z']+$") then
      local before, digits, after = unconfirmed:match("^(.-)([2-9]+)(.*)$")
      if digits then
        local cands = build_pinyin_candidates(digits)
        if #cands > 0 then
          local new_st = {
            confirmed_prefix = confirmed_prefix,
            before_digits = before,
            digits = digits,
            after_digits = after,
            candidates = cands,
            idx = 1,
            expected_input = "",
          }
          local new_input = compose_cycled_input(new_st, cands[1])
          new_st.expected_input = new_input
          env.py_cycle = new_st
          ctx.input = new_input
          return kAccepted
        end
      end
    end

    env.py_cycle = nil
    return kNoop
  end

  -- 任意非 Tab 按键都会结束当前的选拼音循环状态
  env.py_cycle = nil

  -- 场景 1：正处于 1 键标点候选态（input == "1"）
  if input == "1" then
    -- 继续按 2~9 或字母打下一个词：自动上屏逗号，并放行当前按键开始拼新词
    if repr:match("^[2-9a-zA-Z]$") then
      commit_current(ctx)
      return kNoop
    end
    -- 连续按 1 键：先上屏第一个逗号，再重新进入标点态
    if repr == "1" then
      commit_current(ctx)
      ctx:push_input("1")
      return kAccepted
    end
    -- 按回车/确认：直接上屏逗号（避免 wanxiang_t9i 的 Shift+Return 上屏数字 1）
    if repr == "Return" or repr == "KP_Enter" then
      commit_current(ctx)
      return kAccepted
    end
    return kNoop
  end

  -- 场景 1B：正处于数字键盘「.,:」标点候选态（input == "."）
  if input == "." then
    -- 继续按数字或字母：自动上屏首选「.」，并放行当前按键
    if repr:match("^[0-9a-zA-Z]$") then
      commit_current(ctx)
      return kNoop
    end
    -- 连续按「.,:」：先上屏第一个「.」，再重新进入候选态
    if repr == "period" then
      commit_current(ctx)
      ctx:push_input(".")
      return kAccepted
    end
    -- 按回车/确认：直接上屏「.」
    if repr == "Return" or repr == "KP_Enter" then
      commit_current(ctx)
      return kAccepted
    end
    return kNoop
  end

  -- 场景 1C：空闲态在数字键盘按「.,:」（period），绕过 digit_separators 直接进入原生标点候选态
  if repr == "period" and not ctx:is_composing() then
    ctx:push_input(".")
    return kAccepted
  end

  -- 场景 2：正在拼中文九键词（纯 2~9、已选小写拼音与分词符 '），按 1 键 -> 像原生 iOS 一样直接上屏首选词并紧接逗号候选
  if repr == "1" and ctx:is_composing() and input:match("^[2-9a-z']+$") then
    commit_current(ctx)
    ctx:push_input("1")
    return kAccepted
  end

  return kNoop
end

return M
