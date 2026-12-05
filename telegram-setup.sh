#!/bin/zsh
# Connects CommandBridge to your Telegram bot (CameraBar's photo alerts and the chat's commands). Run it in a
# terminal, after creating the bot with @BotFather in Telegram:
#   1. paste the bot token when asked (it isn't shown, and is only saved in ~/.config/home-alexa/telegram.json);
#   2. open the bot's chat in Telegram and send it any message (e.g. /start), then press Return here.
# Quit CommandBridge first (pkill -x CommandBridge): Telegram lets only one program read the bot's messages.
set -eu
# token file: the first argument, else telegram-token.txt next to this script (moved to the Trash once saved)
file=${1:+${1:A}}
cd "${0:A:h}"
file=${file:-$PWD/telegram-token.txt}
dir=~/.config/home-alexa; cfg=$dir/telegram.json
mkdir -p "$dir"; chmod 700 "$dir"
[[ -f "$cfg" ]] || echo '{}' > "$cfg"
chmod 600 "$cfg"
pgrep -x CommandBridge >/dev/null && { echo "CommandBridge is running: quit it first (pkill -x CommandBridge)"; exit 1; }
saved=$(plutil -extract telegram_token raw -o - "$cfg" 2>/dev/null || true)
if [[ -f "$file" ]]; then
    token=$(tr -d " \t\r\n" < "$file"); echo "Token read from $file"
else
    print -n "Bot token from @BotFather (hidden${saved:+; just Return keeps the saved one}): "; read -rs token; echo
fi
[[ -z "$token" ]] && token=$saved
[[ "$token" == *:* ]] || { echo "that doesn't look like a bot token (digits:letters)"; exit 1; }
api="https://api.telegram.org/bot$token"
name=$(curl -fsS "$api/getMe" | plutil -extract result.username raw -o - - 2>/dev/null) \
    || { echo "Telegram doesn't accept this token"; exit 1; }
plutil -replace telegram_token -string "$token" "$cfg"   # saved now, so a rerun only needs Return
echo "Bot: @$name. Open https://t.me/$name on the phone (or search @$name in Telegram), tap Start or send it"
echo "any message, then press Return here."
read -r _
# the newest update that names a chat (a message, or pressing Start); waits up to 30 s for it
chat=""
for try in {1..10}; do
    updates=$(curl -fsS "$api/getUpdates")
    n=$(print -r -- "$updates" | plutil -extract result raw -o - - 2>/dev/null || echo 0)
    for (( i = n - 1; i >= 0 && ${#chat} == 0; i-- )); do
        for kind in message edited_message my_chat_member; do
            chat=$(print -r -- "$updates" | plutil -extract "result.$i.$kind.chat.id" raw -o - - 2>/dev/null || true)
            [[ -n "$chat" ]] && break
        done
    done
    [[ -n "$chat" ]] && break
    (( try == 1 )) && echo "waiting for your message to the bot..."
    sleep 3
done
[[ -n "$chat" ]] || { echo "no message found: send the bot a message (e.g. /start) and run this again"; exit 1; }
plutil -replace telegram_chat -string "$chat" "$cfg"
curl -fsS -o /dev/null --form-string "chat_id=$chat" --form-string "text=CommandBridge connected. Camera alerts and commands work here." "$api/sendMessage"
[[ -f "$file" ]] && mv "$file" ~/.Trash/ && echo "Token file moved to the Trash (empty it when you like)"
echo "Saved in $cfg. Start CommandBridge (open build/CommandBridge.app), then test:"
echo "  build/CommandBridge.app/Contents/MacOS/CommandBridge test-alert 30"
