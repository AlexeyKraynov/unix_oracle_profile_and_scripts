import os
import re
from collections import Counter
from datetime import datetime

# 1. НАСТРОЙКИ ОКНА ИНЦИДЕНТА
START_TIME = datetime.strptime("2026-11-22 02:00:00", "%Y-%m-%d %H:%M:%S")
END_TIME   = datetime.strptime("2026-11-22 05:30:00", "%Y-%m-%d %H:%M:%S")

LOG_DIR = "."
OUT_DIR = "parsed_logs"
MAX_LINES_PER_BLOCK = 4
TOKEN_LIMIT = 50000  # ЖЕСТКИЙ ЛИМИТ ТОКЕНОВ  65000 была ошибка нехватки все равно

FILES = [
    ("db01_crs_alert.log",         "[NODE1-CRS]"),
    ("db02_crs_alert.log",         "[NODE2-CRS]"),
    ("alert_+ASM1.log",               "[NODE1-ASM]"),
    ("alert_+ASM2.log",               "[NODE2-ASM]"),
    ("alert_01_db_20261122.log",   "[NODE1-DB]"),
    ("alert_02_db_20261122.log",   "[NODE2-DB]"),
    ("messages_db01_20261122.txt", "[NODE1-OS]"),
    ("messages_db02_20261122.txt", "[NODE2-OS]"),
]

DATE_PATTERNS = [
    (r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})", "%Y-%m-%dT%H:%M:%S", False),
    (r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})", "%Y-%m-%d %H:%M:%S", False),
    (r"^[A-Z][a-z]{2}\s+([A-Z][a-z]{2}\s+\d+\s+\d{2}:\d{2}:\d{2}\s+\d{4})", "%b %d %H:%M:%S %Y", False),
    (r"^([A-Z][a-z]{2}\s+\d+\s\d{2}:\d{2}:\d{2})", "%Y %b %d %H:%M:%S", True),
]

IGNORE_PATTERNS = [
    # Старые паттерны
    r"Thread \d+ advanced to log sequence",
    r"Current log# \d+ seq#",
    r"Archived Log entry",
    r"Completed checkpoint up to RBA",
    r"Incremental checkpoint up to RBA",
    r"NOTE: ASMB process",
    r"SUCCESS: diskgroup .* was mounted",
    r"alter system set",
    r"Service .* registered",
    r"systemd\[", r"CROND\[", r"audit\[", r"Started Session", r"Removed session",
    r"Created slice", r"Removed slice", r"dhclient\[", r"ntpd\[.*adjust",
    # НОВЫЕ СТРОГИЕ ПАТТЕРНЫ (на основе топ-повторов)
    r"Process termination requested for pid", # Самый частый шум в DB
    r"vdc_process_msg_thread: disk@\d+ disk access failed", # Шум в OS
    r"vdc_recv: vdc\d+ request timeout",
    r"LMS \d+: \d+ GCS shadows cancelled",
    r"BW\d+ started with pid",
    r"LMN started with pid",
    r"LMS\d+ started with pid",
    r"DBWN started with pid",
    r"LMD\d+ started with pid",
]

OS_KEEP_ONLY = re.compile(
    r"(error|fail|warn|crit|alert|emerg|panic|oom|kill|reboot|shutdown|fence|stonith|multipath|scsi|iscsi|nvme|link|bond|eth|ens|timeout|hung|blocked|drop)",
    re.IGNORECASE
)

def parse_timestamp(line):
    for pattern, date_fmt, need_year in DATE_PATTERNS:
        match = re.match(pattern, line)
        if match:
            dt_str = re.sub(r"\s+", " ", match.group(1))
            if need_year:
                dt_str = f"{START_TIME.year} {dt_str}"
            try:
                return datetime.strptime(dt_str, date_fmt)
            except ValueError:
                continue
    return None

def get_signature(lines):
    body = " ".join(line.strip() for line in (lines[1:] if len(lines) > 1 else lines))
    body = re.sub(r"^.*?\d{2}:\d{2}:\d{2}[^\s]*\s*", "", body)
    body = re.sub(r"0x[0-9a-fA-F]+", "0xHEX", body)
    sig = re.sub(r"\d+", "N", body)
    return sig[:140]

def clean_block(block_lines, tag):
    text = "".join(block_lines)
    if any(re.search(p, text) for p in IGNORE_PATTERNS):
        return ""
    if "-OS]" in tag and not OS_KEEP_ONLY.search(text):
        return ""

    lines = list(block_lines)
    lines[0] = re.sub(r"^\d{4}-\d{2}-\d{2}[T ](\d{2}:\d{2}:\d{2})\.\d+([+-]\d{2}:\d{2})?", r"\1", lines[0])
    lines[0] = re.sub(r"^[A-Z][a-z]{2}\s+\d+\s+(\d{2}:\d{2}:\d{2})", r"\1", lines[0])

    if len(lines) > MAX_LINES_PER_BLOCK:
        hidden = len(lines) - MAX_LINES_PER_BLOCK
        lines = lines[:MAX_LINES_PER_BLOCK] + [f"  ... [обрезано {hidden} строк]\n"]

    return f"{tag} " + "".join(lines)

def process_file(filepath, filename, tag, combined_out, global_sig_counter, current_total_tokens):
    base_name, _ = os.path.splitext(filename)
    indiv_log_path = os.path.join(OUT_DIR, f"cut_{base_name}.log")
    indiv_rep_path = os.path.join(OUT_DIR, f"repeats_{base_name}.txt")

    in_window = False
    current_block = []
    file_bytes = 0
    total_blocks = 0
    written_blocks = 0

    last_sig = None
    repeat_count = 0
    file_sig_counter = Counter()

    with open(indiv_log_path, "w", encoding="utf-8") as indiv_out:
        def write_both(text_str):
            nonlocal file_bytes, current_total_tokens
            # Проверка лимита токенов перед записью в combined
            est_tokens = len(text_str.encode("utf-8")) / 2.3
            if current_total_tokens + est_tokens > TOKEN_LIMIT:
                # В индивидуальный лог пишем всё, в combined больше не добавляем
                indiv_out.write(text_str)
                return False 
            
            combined_out.write(text_str)
            indiv_out.write(text_str)
            file_bytes += len(text_str.encode("utf-8"))
            current_total_tokens += est_tokens
            return True

        def flush_block(blk):
            nonlocal last_sig, repeat_count, total_blocks, written_blocks
            formatted = clean_block(blk, tag)
            if not formatted:
                return
            total_blocks += 1
            sig = get_signature(blk)
            file_sig_counter[sig] += 1
            global_sig_counter[f"{tag} {sig}"] += 1

            if sig == last_sig:
                repeat_count += 1
            else:
                if repeat_count > 0:
                    write_both(f"{tag}   >>> [Повторилось еще {repeat_count} раз(а)]\n")
                    repeat_count = 0
                if write_both(formatted):
                    written_blocks += 1
                last_sig = sig

        with open(filepath, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                dt = parse_timestamp(line)
                if dt:
                    if in_window and current_block:
                        flush_block(current_block)
                    in_window = (START_TIME <= dt <= END_TIME)
                    current_block = [line] if in_window else []
                else:
                    if in_window:
                        current_block.append(line)

            if in_window and current_block:
                flush_block(current_block)
            if repeat_count > 0:
                write_both(f"{tag}   >>> [Повторилось еще {repeat_count} раз(а)]\n")

    with open(indiv_rep_path, "w", encoding="utf-8") as rep_out:
        rep_out.write(f"Топ повторяющихся шаблонов для {filename} (встретились > 1 раза):\n")
        rep_out.write("=" * 75 + "\n")
        for sig, count in file_sig_counter.most_common(50):
            if count > 1:
                rep_out.write(f"[{count:>5}x] {sig}\n")

    return file_bytes, written_blocks, total_blocks

def main():
    os.makedirs(OUT_DIR, exist_ok=True)

    combined_path = os.path.join(OUT_DIR, "00_combined_for_gemma.log")
    stats_path    = os.path.join(OUT_DIR, "00_statistics.txt")
    top_all_path  = os.path.join(OUT_DIR, "00_top_repeats_ALL.txt")

    total_bytes = 0
    current_total_tokens = 0
    stats_lines = [
        f"Окно анализа: {START_TIME} -> {END_TIME}",
        f"Лимит строк на блок: {MAX_LINES_PER_BLOCK}",
        f"Целевой лимит токенов: {TOKEN_LIMIT}",
        "-" * 75,
        f"{'Файл':<32} | {'Размер (КБ)':>11} | {'~Токенов':>9} | {'Блоков (уник/всего)'}",
        "-" * 75,
    ]
    global_sig_counter = Counter()

    with open(combined_path, "w", encoding="utf-8") as combined_out:
        for filename, tag in FILES:
            filepath = os.path.join(LOG_DIR, filename)
            if not os.path.exists(filepath):
                stats_lines.append(f"{filename:<32} | {'НЕ НАЙДЕН':>11} | {'-':>9} | -")
                continue

            file_bytes, written_blocks, total_blocks = process_file(
                filepath, filename, tag, combined_out, global_sig_counter, current_total_tokens
            )
            # Обновляем глобальный счетчик токенов на основе того, что реально попало в combined
            current_total_tokens += (file_bytes / 2.3)
            
            kb = file_bytes / 1024
            tokens = int(file_bytes / 2.3)
            total_bytes += file_bytes
            stats_lines.append(f"{filename:<32} | {kb:>8.1f} КБ | {tokens:>9} | {written_blocks} / {total_blocks}")

    total_kb = total_bytes / 1024
    total_tokens = int(total_bytes / 2.3)
    stats_lines.append("-" * 75)
    stats_lines.append(f"{'ИТОГО':<32} | {total_kb:>8.1f} КБ | {total_tokens:>9} |")

    with open(stats_path, "w", encoding="utf-8") as st_out:
        st_out.write("\n".join(stats_lines) + "\n")

    with open(top_all_path, "w", encoding="utf-8") as top_out:
        top_out.write("ТОП-100 самых частых шаблонов сообщений по всем логам:\n")
        top_out.write("=" * 75 + "\n")
        for sig, count in global_sig_counter.most_common(100):
            if count > 1:
                top_out.write(f"[{count:>5}x] {sig}\n")

    print("\n".join(stats_lines))
    print(f"\nВсе файлы сохранены в папку: ./{OUT_DIR}/")

if __name__ == "__main__":
    main()
