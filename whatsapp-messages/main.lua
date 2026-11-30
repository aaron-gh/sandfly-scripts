local manifest = {
  id = 'whatsapp-messages',
  name = 'WhatsApp messages',
  version = '4.0',
  author = 'Aaron Hewitt',
  minApiVersion = 6,
  testedApiVersion = 7,
  description = 'Reads each message in a WhatsApp chat as one item: sender, content, the message it replies to, and time. Play, playback speed and the other buttons in a message are in its Actions menu. In the chats list, swiping skips each chat\'s photo, which opens the profile from the chat\'s Actions menu. In a chat, one command records or sends a voice message: when not recording, it presses the voice message button, which starts a locked recording, and keeps SandFly quiet while you record, so that notifications are not heard. SandFly speaks again when you press Pause, Send or Cancel, or move focus yourself. Two more commands go to the unread messages and to the newest messages of a chat. Settings read each chat with its unread count first, and the voice message button by a short name.',
  apps = {
    { package = 'com.whatsapp', activity = 'Conversation' },
    { package = 'com.whatsapp', activity = 'HomeActivity' },
    { package = 'com.whatsapp.w4b', activity = 'Conversation' },
    { package = 'com.whatsapp.w4b', activity = 'HomeActivity' },
  },
  permissions = { 'screen', 'actions', 'speech', 'input' },
  settings = {
    { key = 'expandLong', type = 'switch', title = 'Expand long messages', default = true },
    { key = 'unreadFirst', type = 'switch', title = 'Unread count first in the chats list',
      summary = 'Each chat is read with the number of unread messages first, then the name, the sender, the last message, the time and whether it is muted.' },
    { key = 'shortVoiceButton', type = 'switch', title = 'Short name for the voice message button',
      summary = 'The voice message button is read as Voice message, without WhatsApp\'s description of how to hold, swipe and lift it.' },
  },
  -- Assigned in Commands > Scripts.
  commands = {
    { id = 'vn', title = 'Record or send a voice message' },
    { id = 'unread', title = 'Go to unread messages' },
    { id = 'newest', title = 'Go to the newest messages' },
  },
  rules = {
    { match = { parentId = 'list', className = 'ViewGroup' }, group = true, activity = 'Conversation' },
    -- A double tap on a photo message opens the photo, not the row.
    { id = 'conversation_row_image', activate = { id = 'image' }, activity = 'Conversation' },
    {
      match = { clickable = true, inside = { parentId = 'list', className = 'ViewGroup' } },
      hide = 'all',
      activity = 'Conversation',
    },
    {
      match = { className = 'SeekBar', inside = { parentId = 'list', className = 'ViewGroup' } },
      hide = true,
      silence = true,
      activity = 'Conversation',
    },
    -- A voice message's time, which counts up each second while it plays.
    {
      match = { id = 'description', inside = { parentId = 'list', className = 'ViewGroup' } },
      silence = true,
      activity = 'Conversation',
    },
    -- The photo of each chat in the chats list and the Communities tab. It is in the chat's
    -- Actions menu instead.
    { match = { id = 'contact_selector', parentId = 'contact_row_container' }, hide = 'all', activity = 'HomeActivity' },
    { match = { id = 'contact_photo', parentId = 'contact_row_container' }, hide = true, activity = 'HomeActivity' },
  },
}

local tr = sf._

-- A message row is read with one search, which gives the row and everything in it, so that the
-- rest of the script looks things up in the script instead of asking WhatsApp again. Every call
-- to the app takes time, more than the 30 milliseconds SandFly waits for onFocus, so the row is
-- read after onFocus returns and said when it is ready.
local MAX_ROW_ITEMS = 200
local MAX_BUTTONS = 24
local MAX_OPTIONS = 20
local MAX_REACTIONS = 8
local MAX_NOTICES = 5
local LABEL_DEPTH = 3
local MAX_BUBBLE_ITEMS = 60
local MAX_BUBBLE_TEXTS = 6

local function present(text)
  if text ~= nil and text ~= '' then
    return text
  end
end

-- Joins the parts that aren't nil, false or empty.
local function join(parts, separator)
  local kept = {}
  for i = 1, parts.n or #parts do
    local part = parts[i]
    if part and part ~= '' then
      kept[#kept + 1] = part
    end
  end
  return table.concat(kept, separator)
end

local function short_id(item)
  return (item.id or ''):match('[^/]*$')
end

-- Removes the direction marks WhatsApp adds, U+200B to U+200F, U+202A to U+202E and U+2066 to
-- U+2069, and the "~" before a name the contact list doesn't have.
local function clean(text)
  text = (text or ''):gsub('\226\128[\139-\143\170-\174]', '')
  text = text:gsub('\226\129[\166-\169]', '')
  -- The narrow no-break space after the "~", U+202F.
  text = text:gsub('\226\128\175', ' ')
  text = text:match('^%s*(.-)%s*$')
  text = text:gsub('^~%s*', '')
  return (text:match('^%s*(.-)%s*$'))
end

-- Gives the list of messages that the row is in, or nil if the item isn't a message row.
local function list_of(item)
  if short_id(item):sub(1, 17) ~= 'conversation_row_' then
    return nil
  end
  local parent = item:parent()
  if parent and (parent.id or ''):sub(-5) == '/list' then
    return parent
  end
end

-- The row and everything in it, by short id.
local function read_row(row, list)
  local items = row:findAll({}, MAX_ROW_ITEMS)
  local by_id = {}
  for _, item in ipairs(items) do
    local id = short_id(item)
    if id ~= '' then
      local found = by_id[id]
      if not found then
        found = {}
        by_id[id] = found
      end
      found[#found + 1] = item
    end
  end
  return { node = row, list = list, items = items, by_id = by_id }
end

local function first(r, id)
  local found = r.by_id[id]
  return found and found[1]
end

local function all_of(r, id, limit)
  local found = r.by_id[id] or {}
  local result = {}
  for i = 1, math.min(#found, limit) do
    result[i] = found[i]
  end
  return result
end

local function text_in(r, id)
  local found = first(r, id)
  return found and clean(found.text) or ''
end

local function main_of(r)
  return first(r, 'main_layout') or first(r, 'polls_main_layout')
end

-- Sent messages have a delivery status and sit against the right edge.
local function is_outgoing(r)
  if first(r, 'status') then
    return true
  end
  local main = main_of(r)
  local row = r.node
  return main ~= nil and row.bounds.right - main.bounds.right < main.bounds.left - row.bounds.left
end

-- Whether the chat is a group, and the contact's name if not, kept for each chat.
local chats = {}

-- In a chat with one person, the messages from them have no name and no picture.
local function contact_name(list)
  if not list then
    return ''
  end
  local chat = chats[list.handle]
  if not chat then
    local is_group = false
    for _, id in ipairs({ 'name_in_group_tv', 'group_profile_pic', 'group_profile_initials' }) do
      if list:find(id) then
        is_group = true
        break
      end
    end
    local title = not is_group and sf.screen.find('conversation_contact_name') or nil
    chat = { name = title and clean(title.text) or '' }
    chats[list.handle] = chat
  end
  return chat.name
end

-- Splits "54 seconds, 09:11, played" into the body, the time and what follows the time.
local function split_time(rest)
  local init = 1
  while true do
    local s, e, time = rest:find(',%s*(%d%d?:%d%d)', init)
    if not s then
      return nil
    end
    local tail = rest:sub(e + 1)
    local ampm = tail:match('^%s?[aApP][mM]')
    if ampm then
      time = time .. ampm
      tail = tail:sub(#ampm + 1)
    end
    if tail == '' then
      return rest:sub(1, s - 1), time, nil
    end
    local state = tail:match('^,%s*(.*)$')
    if state then
      return rest:sub(1, s - 1), time, state
    end
    init = s + 1
  end
end

-- "Alex Smith, voice message, 54 seconds, 09:11, played" names the sender first, then the kind and
-- length, the time and the state. The row's id tells a voice message or a sound file in any
-- language of WhatsApp, and the time on the row finds the time in the description, so the words
-- around it can be in any language: "Pesan Budi, pesan suara, 26 detik, 06.35, telah diputar".
-- A sound file's row also shows the file name.
local VOICE_ROWS = { conversation_row_voice_note = true, conversation_row_audio = true }

local function voice_of(r)
  if r.voice == nil then
    r.voice = false
    local kind = short_id(r.node)
    if VOICE_ROWS[kind] then
      local main = first(r, 'main_layout')
      local description = clean(main and main.contentDescription)
      local time = text_in(r, 'date')
      local before, state = description, ''
      local at = time ~= '' and description:find(', ' .. time, 1, true)
      if at then
        before = description:sub(1, at - 1)
        state = (description:sub(at + 2 + #time):gsub('^,%s*', ''))
      else
        local body, found, rest = split_time(description)
        if body then
          before, time, state = body, found, rest or ''
        end
      end
      -- The first part names the sender in WhatsApp's words, such as "Pesan Budi".
      local body = before:match('^[^,]*,%s*(.*)$') or before
      local picture = first(r, 'picture') or first(r, 'participant_picture')
      local file = kind == 'conversation_row_audio' and text_in(r, 'description') or ''
      r.voice = {
        sender = picture and clean(picture.contentDescription) or '',
        body = join({ body, file }, ', '),
        time = time,
        state = state,
      }
    end
  end
  return r.voice or nil
end

-- "Poll from Alex Smith, next event.\nSelect one or more\n..."; each option reads "Name, 2 votes".
local function poll_of(r)
  if r.poll == nil then
    r.poll = false
    local main = first(r, 'polls_main_layout')
    if main and text_in(r, 'poll_name') == '' then
      -- WhatsApp may leave the question and the options out of what screen readers see, as in
      -- Indonesian. The poll's description still has them: "Polling Anda, Test?.\nPilih satu\n
      -- Jumlah suara terbanyakYa 1 suara. 07.11." Its first part names the sender, and the time
      -- is said on its own.
      local text = clean(main.contentDescription)
      local time = text_in(r, 'date')
      if time ~= '' then
        text = text:gsub('[%.%s]*' .. time:gsub('%p', '%%%0') .. '[%.%s]*$', '')
      end
      text = text:match('^[^,]*,%s*(.*)$') or text
      text = text:gsub('%s*\n%s*', ', ')
      r.poll = { sender = '', body = text ~= '' and (tr('poll') .. ': ' .. text) or tr('poll') }
    elseif main then
      local name = text_in(r, 'poll_name')
      local description = main.contentDescription or ''
      local end_at = description:find(', ' .. name .. '.', 1, true)
      local parts = { tr('poll') .. ': ' .. name, text_in(r, 'poll_type_text') }
      for _, option in ipairs(all_of(r, 'poll_option_main_layout', MAX_OPTIONS)) do
        local label = clean(option.contentDescription)
        parts[#parts + 1] = option.checked and (tr('selected') .. ' ' .. label) or label
      end
      local prefix = 'Poll from '
      r.poll = {
        sender = description:sub(1, #prefix) == prefix and end_at
            and clean(description:sub(#prefix + 1, end_at - 1)) or '',
        body = join(parts, '. '),
      }
    end
  end
  return r.poll or nil
end

-- A message from the same sender as the one before it has no name of its own.
local function sender_of(r, depth)
  depth = depth or 3
  local named = text_in(r, 'name_in_group_tv')
  if named ~= '' then
    return named
  end
  -- A group member with no name shows only the phone number, which WhatsApp leaves out of what
  -- screen readers see, so it is used only where it is there.
  local number = text_in(r, 'secondary_name_in_group_tv')
  if number ~= '' then
    return number
  end
  local known = (voice_of(r) or poll_of(r) or {}).sender
  if present(known) then
    return known
  end
  -- An empty name is still a name of its own: the message isn't from the sender of the message
  -- before it, so no sender is said rather than the wrong one.
  if first(r, 'name_in_group_tv') then
    return ''
  end
  if is_outgoing(r) then
    return tr('You')
  end
  if depth > 0 and r.list then
    local rows = r.rows or r.list:children()
    for i, sibling in ipairs(rows) do
      if sibling == r.node then
        local previous = i > 1 and rows[i - 1] or nil
        if previous then
          local p = read_row(previous, r.list)
          p.rows = rows
          if not is_outgoing(p) then
            local name = present(sender_of(p, depth - 1))
            if name then
              return name
            end
          end
        end
        break
      end
    end
  end
  return contact_name(r.list)
end

-- "Voice message, 2 minutes, 33 seconds elapsed", or "Pesan suara, 3 detik berlalu." in Indonesian.
-- The seek bar's position tells whether it has played, in any language, and the part after the
-- first comma is said.
local function elapsed_of(r)
  local seek_bar = first(r, 'audio_seekbar')
  local position = seek_bar and seek_bar.range and seek_bar.range.current or 0  if position <= 0 then
    return ''
  end
  local label = clean(seek_bar.contentDescription)
  return (label:match('^[^,]*,%s*(.-)%.?$') or '')
end

local function label_of(item, depth)
  depth = depth or LABEL_DEPTH
  local own = clean(present(item.contentDescription) or item.text)
  if own ~= '' or depth == 0 then
    return own
  end
  for _, child in ipairs(item:children()) do
    local label = label_of(child, depth - 1)
    if label ~= '' then
      return label
    end
  end
  return ''
end

local function document_of(r)
  if short_id(r.node) ~= 'conversation_row_document' then
    return ''
  end
  -- The file's name, before the first text in the document, which is "Forwarded" on a forwarded one.
  local content = first(r, 'content')
  local label = present(text_in(r, 'title')) or (content and label_of(content)) or ''
  return label ~= '' and (tr('document') .. ': ' .. label) or tr('document')
end

-- "Enlarge photo", or "Photo 331 kB" before it is downloaded.
local function photo_of(r)
  if short_id(r.node) ~= 'conversation_row_image' then
    return ''
  end
  -- The image's label is "Enlarge photo", or "Perbesar foto" in Indonesian, so only the size of a
  -- photo that isn't downloaded is kept from it.
  local image = first(r, 'image')
  local label = clean(image and image.contentDescription)
  local size = label:match('%d[%d.,]*%s*[kKMG]?B')
  return size and (tr('photo') .. ' ' .. size) or tr('photo')
end

-- A video reads as "video", whatever WhatsApp's language, with its caption after it.
local function video_of(r)
  return short_id(r.node) == 'conversation_row_video' and tr('video') or ''
end

-- The quote's frame and holder have no text of their own, so Android leaves them out of what a
-- screen reader sees; only the quote's title and text are there.
local function reply_of(r)
  -- A group member with no name shows only the phone number, under the empty name.
  local author = present(text_in(r, 'quoted_title')) or text_in(r, 'quoted_subtitle')
  local quoted = text_in(r, 'quoted_text')
  if author == '' and quoted == '' then
    return ''
  end
  return join({ (tr('in reply to') .. ' ' .. author):match('^%s*(.-)%s*$'), quoted }, ': ')
end

-- A link's preview repeats the link; only a title that isn't the address is worth saying, unless
-- the message is only the link, which WhatsApp then shows as the preview alone.
local function preview_of(r, alone)
  local title = text_in(r, 'title')
  local is_address = title:find('^https?://') or title:find('^www%.')
  local named
  if title ~= '' and not is_address then
    named = title
  elseif alone then
    named = present(text_in(r, 'url')) or title
  end
  if not present(named) then
    return ''
  end
  return tr(first(r, 'play_button') and 'video link' or 'link') .. ': ' .. named
end

-- The time and status are said on their own, so a message of a kind not handled above is read
-- from the rest of the text in its bubble.
local SKIP_IDS = {
  date = true, status = true, name_in_group_tv = true, secondary_name_in_group_tv = true,
  conversation_row_date_divider = true, group_profile_initials = true,
}
local function bubble_text_of(r)
  -- A bubble that describes itself, as a voice message's does, already says the time and the
  -- state, and the texts in it would say them again.
  local main = main_of(r) or r.node
  local own = clean(main.contentDescription)
  if own ~= '' then
    r.described = true
    return own
  end
  -- A text message's bubble has nothing to say of its own, so screen readers don't see it.
  local texts, seen = {}, {}
  for _, item in ipairs(main:findAll({}, MAX_BUBBLE_ITEMS)) do
    if #texts >= MAX_BUBBLE_TEXTS then
      break
    end
    if not SKIP_IDS[short_id(item)] then
      local own = clean(present(item.contentDescription) or item.text)
      if own ~= '' and not seen[own] then
        seen[own] = true
        texts[#texts + 1] = own
      end
    end
  end
  return table.concat(texts, ', ')
end

local function reactions_of(r)
  local reactions = {}
  for _, reaction in ipairs(all_of(r, 'reaction_bubble_emoji_text', MAX_REACTIONS)) do
    reactions[#reactions + 1] = clean(reaction.text)
  end
  if #reactions == 0 then
    return ''
  end
  return tr('reactions') .. ' ' .. table.concat(reactions, ' ')
end

local function describe(r)
  local voice = voice_of(r)
  local poll = not voice and poll_of(r) or nil
  local body
  if voice then
    body = voice.body
  elseif poll then
    body = poll.body
  else
    local text = present(text_in(r, 'message_text')) or text_in(r, 'caption')
    body = join({ present(document_of(r)) or present(photo_of(r)) or video_of(r), text }, ', ')
  end
  local notices = {}
  for _, info in ipairs(all_of(r, 'info', MAX_NOTICES)) do
    notices[#notices + 1] = clean(info.text)
  end
  local preview = preview_of(r, body == '')
  local other = (body == '' and preview == '') and bubble_text_of(r) or ''
  if body == '' and preview == '' and other == '' then
    return #notices > 0 and table.concat(notices, ', ') or nil
  end
  local status = first(r, 'status')
  local time = voice and voice.time or text_in(r, 'date')
  local state = voice and present(voice.state) or (status and status.contentDescription)
  local parts = table.pack(
    sender_of(r),
    present(body) or present(preview) or other,
    voice and elapsed_of(r),
    first(r, 'edit_label') and tr('edited'),
    body ~= '' and preview,
    reply_of(r),
    reactions_of(r),
    not r.described and join({ time, state, text_in(r, 'conversation_row_date_divider') }, ', ')
  )
  for _, notice in ipairs(notices) do
    parts.n = parts.n + 1
    parts[parts.n] = notice
  end
  return join(parts, ', ')
end

local function inside(item, outer)
  local b, o = item.bounds, outer.bounds
  return b and o and b.left >= o.left and b.top >= o.top and b.right <= o.right and b.bottom <= o.bottom
end

-- WhatsApp's "Read more", "Baca selengkapnya" in Indonesian, is a link with no id at the end of a
-- long message's text. The other links in the text are addresses, phone numbers and emails, which
-- the text holds and which have dots, slashes, @ or digits. So the link with none of those whose
-- label isn't in the text is "Read more", in any language. An address that the cut-off text shows
-- only in part still has its dots.
local function read_more_in(r)
  local holder = first(r, 'message_text') or first(r, 'caption')
  local text = holder and clean(holder.text):lower() or ''
  for _, item in ipairs(r.items) do
    local label = clean(item.contentDescription)
    if label == 'Read more' then
      return item
    end
    if holder and item ~= holder and label ~= '' and item.clickable and short_id(item) == ''
        and not label:find('[%./@%d]') and inside(item, holder)
        and not text:find(label:lower(), 1, true) then
      return item
    end
  end
end

local EXPAND_ATTEMPTS = 4
local EXPAND_DELAY = 250

-- Each focus is counted, so that a row read after focus moved on isn't said.
local focus_count = 0

-- WhatsApp cuts a long message off in the screen's text, so open it and say the whole message.
local function expand(row, list, read_more, count)
  read_more:click()
  local current = row
  for _ = 1, EXPAND_ATTEMPTS do
    sf.sleep(EXPAND_DELAY)
    current = current:refresh() or current
    if not read_more_in(read_row(current, list)) then
      break
    end
  end
  local text = describe(read_row(current, list))
  if text and count == focus_count then
    sf.speak(text, { interrupt = true })
  end
end

local expand_long = sf.settings.get('expandLong') ~= false
local apply_reading_rules -- below
sf.onSettingChange(function(key, value)
  if key == 'expandLong' then
    expand_long = value ~= false
  elseif key == 'unreadFirst' or key == 'shortVoiceButton' then
    apply_reading_rules()
  end
end)

sf.onWindowChange(function()
  chats = {}
end)

-- Reads the focused row and says it, or what SandFly would have said, [fallback], if it isn't a
-- message.
local function say_row(item, fallback, count)
  local list = list_of(item)
  local r = list and read_row(item, list)
  local read_more = r and expand_long and read_more_in(r)
  if read_more then
    expand(item, list, read_more, count)
    return
  end
  local text = r and describe(r) or fallback
  if count == focus_count and present(text) then
    sf.speak(text, { interrupt = true })
  end
end

local end_quiet_on_input -- below
sf.onFocus(function(item, text)
  end_quiet_on_input()
  focus_count = focus_count + 1
  -- Only the id is looked at here, which needs no call to WhatsApp.
  if short_id(item):sub(1, 17) ~= 'conversation_row_' then
    return
  end
  -- sf.run would start reading at once, inside onFocus's time, and SandFly turns the script off
  -- when it runs out of time again and again. A timer reads the row once onFocus has returned.
  sf.setTimeout(say_row, 0, item, text, focus_count)
  return false
end)

local SKIPPED_BUTTONS = {
  name_in_group = true, contact_photo_view = true, url_layout = true, poll_option_vote_checkbox = true,
  info = true,
}

-- downloading is true while the row has a Download button, so its photo isn't there yet.
local function title_of(button, downloading)
  local id = short_id(button)
  if id == 'bubble_quoted_message_frame' then
    return tr('Go to replied message')
  elseif id == 'reactions_bubble_layout' then
    return tr('View reactions')
  elseif id == 'link_preview_frame' then
    return tr('Open link')
  elseif id == 'poll_option_main_layout' then
    return tr('Vote') .. ': ' .. label_of(button)
  elseif id == 'image' then
    return downloading and '' or tr('Open photo')
  elseif id == 'polls_main_layout' then
    local label = label_of(button)
    return label:lower() == 'enlarge photo' and label or ''
  elseif id == 'control_btn' then
    return (button.className or ''):sub(-11) == 'ImageButton' and label_of(button) or tr('Download')
  elseif SKIPPED_BUTTONS[id] then
    return ''
  end
  local label = label_of(button)
  return label:find('^https?://') and tr('Open link') or label
end

-- The label of an item's click action, where the app gave it one, such as "view profile".
local ACTION_CLICK = 16
local function click_label(item)
  for _, action in ipairs(item.actions or {}) do
    if action.id == ACTION_CLICK and action.label ~= 'click' then
      return (clean(action.label):gsub('^%l', string.upper))
    end
  end
  return ''
end

local MAX_CHAT_ITEMS = 20

-- A chat in the chats list, whose photo, hidden by the rules, opens the contact's or group's
-- profile. The action has the name WhatsApp gives the photo, in WhatsApp's language. A community's
-- photo can't be clicked itself; the frame around it can.
local function chat_actions(row)
  local photo, frame
  for _, item in ipairs(row:findAll({}, MAX_CHAT_ITEMS)) do
    local id = short_id(item)
    if id == 'contact_photo' or id == 'parent_stack_photo' then
      photo = photo or item
    elseif id == 'contact_selector' then
      frame = frame or item
    end
  end
  local target = photo and photo.clickable and photo or frame
  if not target then
    return
  end
  local title = present(click_label(target))
    or (photo and (present(click_label(photo)) or present(clean(photo.contentDescription))))
    or tr('View profile')
  return {
    {
      title = title,
      run = function()
        if not target:click() then
          target:tap()
        end
      end,
    },
  }
end

sf.onActions(function(item)
  if short_id(item) == 'contact_row_container' then
    return chat_actions(item)
  end
  if not list_of(item) then
    return
  end
  local actions, titles = {}, {}
  local buttons = item:findAll({ clickable = true }, MAX_BUTTONS)
  local downloading = false
  for _, button in ipairs(buttons) do
    if short_id(button) == 'control_btn' and (button.className or ''):sub(-11) ~= 'ImageButton' then
      downloading = true
    end
  end
  for _, button in ipairs(buttons) do
    if button ~= item and not button:find('group_profile_initials') and not button:find('group_profile_pic') then
      local title = title_of(button, downloading)
      if title ~= '' and not titles[title] then
        titles[title] = true
        actions[#actions + 1] = {
          title = title,
          run = function()
            if not button:click() then
              button:tap()
            end
          end,
        }
      end
    end
  end
  return actions
end)

-- The voice message command finds its buttons by view id, so it works in any language.
local MIC = 'voice_note_btn'
local SEND = 'draft_send_v2'
local DURATION = 'voice_note_info_v2'

local function visible(query)
  local found = sf.screen.find(query)
  if found and found.visible then
    return found
  end
end

local function is_recording()
  return visible(SEND) ~= nil and visible(DURATION) ~= nil
end

local function has_id(item, id)
  return item ~= nil and item.id ~= nil and item.id:find(':id/' .. id .. '$') ~= nil
end

-- SandFly is muted while recording, so that notifications aren't recorded. A mute lasts at most
-- 10 seconds, so it is renewed.
local MUTE_MS = 10000
local quiet = false
local renew_timer = nil

-- The script's own focus and press of the button don't end the quiet.
local OWN_ACTIONS_MS = 1500
local own_actions_until = 0

-- After sending, WhatsApp moves focus around for a moment.
local AFTER_SEND_MS = 2000

local function mute(ms)
  sf.feedback.mute({ speech = true, sounds = true }, ms or MUTE_MS)
end

local function stop_quiet()
  if not quiet then
    return
  end
  quiet = false
  if renew_timer then
    sf.clearTimer(renew_timer)
    renew_timer = nil
  end
  sf.feedback.unmute()
end

local function start_quiet()
  quiet = true
  mute()
  renew_timer = sf.setInterval(function()
    if not quiet then
      return
    end
    if is_recording() then
      mute()
    else
      stop_quiet()
    end
  end, MUTE_MS - 1000)
end

-- Pause, Send, Cancel or any other press ends the quiet.
sf.onClick(function(event)
  if quiet and sf.clock() >= own_actions_until then
    stop_quiet()
  end
  if has_id(event.node, SEND) then
    mute(AFTER_SEND_MS)
  end
end)

-- So does focus moved by the user.
end_quiet_on_input = function()
  if quiet and sf.clock() >= own_actions_until then
    stop_quiet()
  end
end

sf.onAppLeave(function()
  stop_quiet()
end)

local function send()
  stop_quiet()
  local button = visible(SEND)
  if button and sf.screen.click(button) then
    mute(AFTER_SEND_MS)
    sf.vibrate(80)
  else
    sf.message(tr('The send button could not be pressed'))
  end
end

local function record()
  local mic = visible(MIC)
  if not mic then
    sf.message(tr('No voice message button on this screen'))
    return
  end
  own_actions_until = sf.clock() + OWN_ACTIONS_MS
  start_quiet()
  -- The button has no click action, and a tap doesn't record. The activate command, as a double tap,
  -- starts a locked recording.
  mic:focus()
  sf.sleep(100)
  if sf.commands.run('PERFORM_CLICK_ACTION') == false then
    stop_quiet()
    sf.message(tr('The voice message button could not be pressed'))
    return
  end
  for _ = 1, 20 do
    sf.sleep(100)
    if is_recording() then
      sf.vibrate({ 60, 80, 60 })
      return
    end
  end
  stop_quiet()
  sf.message(tr('The recording did not lock'))
end

sf.onCommand('vn', function()
  if is_recording() then
    send()
  else
    record()
  end
end)

-- The divider above the first unread message of a chat, and the one WhatsApp shows instead, with a
-- Meta AI summary, when there are many.
local UNREAD_DIVIDERS = { 'unread_divider_tv', 'meta_ai_unread_tv' }
local MESSAGES = { id = 'list', className = 'ListView' }

-- A divider in the list counts even when not shown, as WhatsApp can put it under the title bar.
-- Focusing it brings it into view.
local function find_divider()
  for _, id in ipairs(UNREAD_DIVIDERS) do
    local divider = sf.screen.find(id)
    if divider then
      return divider
    end
  end
end

-- With many unread messages, the divider is many screens up.
local SCROLLS_UP = 60
local SCROLLS_DOWN = 60

-- WhatsApp adds the rows a scroll brings into view over a moment.
local SETTLE_MS = 250
local LOOK_EVERY_MS = 100

local function scroll_to_divider(direction, times)
  for i = 1, times do
    local list = sf.screen.find(MESSAGES)
    if not list then
      return nil
    end
    local scrolled = direction == 'up' and list:scrollBackward() or list:scrollForward()
    if not scrolled then
      return nil
    end
    local until_ms = sf.clock() + SETTLE_MS
    repeat
      local divider = find_divider()
      if divider then
        return divider
      end
      sf.sleep(LOOK_EVERY_MS)
    until sf.clock() >= until_ms
  end
end

sf.onCommand('unread', function()
  if not sf.screen.find(MESSAGES) then
    sf.message(tr('Open a chat first'))
    return
  end
  local divider = find_divider() or scroll_to_divider('up', SCROLLS_UP)
    or scroll_to_divider('down', SCROLLS_DOWN)
  if divider then
    divider:focus()
  else
    sf.message(tr('No unread messages in this chat'))
  end
end)

-- Shown while the chat is scrolled up.
local NEWEST_BUTTON = 'scroll_bottom'
local NEWEST_WAIT_MS = 600

local function last_row()
  local list = sf.screen.find(MESSAGES)
  local rows = list and list:children() or {}
  for i = #rows, 1, -1 do
    if rows[i].visible then
      return rows[i]
    end
  end
end

sf.onCommand('newest', function()
  if not sf.screen.find(MESSAGES) then
    sf.message(tr('Open a chat first'))
    return
  end
  local button = sf.screen.find(NEWEST_BUTTON)
  if button and button.visible and sf.screen.click(button) then
    sf.sleep(NEWEST_WAIT_MS)
  end
  local row = last_row()
  if row then
    row:focus()
  end
end)

-- The rules of the reading settings, added while each is on. Parts a chat doesn't have are left out.
local reading_rules = {}

apply_reading_rules = function()
  for _, rule in ipairs(reading_rules) do
    sf.rules.remove(rule)
  end
  reading_rules = {}
  if sf.settings.get('unreadFirst') then
    reading_rules[#reading_rules + 1] = sf.rules.add({
      id = 'contact_row_container',
      activity = 'HomeActivity',
      read = {
        { from = 'conversations_row_message_count' },
        { from = 'conversations_row_contact_name' },
        { from = 'msg_from_tv' },
        { from = 'message_type_indicator' },
        { from = 'single_msg_tv' },
        { from = 'conversations_row_date', before = tr('at') },
        { from = 'mute_indicator' },
      },
    })
  end
  if sf.settings.get('shortVoiceButton') then
    -- The button is an image to Android, so its role is set too.
    reading_rules[#reading_rules + 1] =
      sf.rules.add({
        id = 'voice_note_btn', activity = 'Conversation', label = tr('Voice message'), role = 'button',
      })
  end
end

apply_reading_rules()
