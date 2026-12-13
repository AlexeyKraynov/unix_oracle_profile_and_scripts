# ==============================================================================
# Author:      Alexey Kraynov
# Repository:  https://github.com/AlexeyKraynov/unix_oracle_profile_and_scripts
# Description: Python script for python cutting of Oracle DB alert.log  (parameters for file and dates period is in last 5 lines of this script)
# Usage: 
#              Edit input_filename = alert_db1_100k.log  in the end of this script
#              Edit start = '2026-11-25 00:00:00'
#              Edit end =   '2026-11-25 23:59:59'
# 
#              python date_cut.py
# ==============================================================================


import datetime
import time
import os
import re

def crop_log_by_date(input_file, output_file, start_date_str, end_date_str):
    """
    Crops a log file by a date interval and analyzes ORA/TNS errors,
    providing a detailed report with examples and duration of each error.
    """
    current_run_time = datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S')
    
    # 1. PRE-PROCESSING PHASE
    pre_start_time = time.time()
    try:
        input_size_bytes = os.path.getsize(input_file)
        input_size_mb = input_size_bytes / (1024 * 1024)
        abs_input_path = os.path.abspath(input_file)
        
        print(f"Analyzing source file... Please wait.")
        with open(input_file, 'r', encoding='utf-8', errors='ignore') as f:
            total_lines_in = sum(1 for _ in f)
            
        pre_end_time = time.time()
        pre_duration = pre_end_time - pre_start_time
        
        speed_mb_per_sec = 10.0 
        estimated_time = input_size_mb / speed_mb_per_sec
        
        print("\n" + "="*80)
        print(f"PRE-PROCESSING INFORMATION | Run Date: {current_run_time}")
        print("="*80)
        print(f"Selected File: {abs_input_path}")
        print(f"File Size:     {input_size_mb:.2f} MB")
        print(f"Total Lines:   {total_lines_in}")
        print(f"Target Range:  {start_date_str} ---> {end_date_str}")
        print(f"Est. Speed:    {speed_mb_per_sec} MB/sec")
        print(f"Est. Duration: {estimated_time:.2f} sec.")
        print(f"Pre-process took: {pre_duration:.2f} sec.")
        print("="*80 + "\nStarting processing...\n")
        
    except FileNotFoundError:
        print(f"Error: File {input_file} not found.")
        return

    # 2. MAIN PROCESSING PHASE
    start_perf_time = time.time()
    abs_output_path = os.path.abspath(output_file)
    analysis_file = output_file + "_analysis.txt"
    abs_analysis_path = os.path.abspath(analysis_file)
    
    target_start = datetime.datetime.strptime(start_date_str, '%Y-%m-%d %H:%M:%S')
    target_end = datetime.datetime.strptime(end_date_str, '%Y-%m-%d %H:%M:%S')
    log_format = '%a %b %d %H:%M:%S %Y'
    
    error_pattern = re.compile(r'(ORA-\d+|TNS-\d+)')
    error_stats = {}
    
    lines_saved = 0
    src_first_date = None
    src_last_date = None
    res_first_date = None
    res_last_date = None
    keep_block = False
    current_log_date = None

    with open(input_file, 'r', encoding='utf-8', errors='ignore') as infile:
        with open(output_file, 'w', encoding='utf-8') as outfile:
            for line in infile:
                try:
                    date_part = line[:24].strip()
                    log_date = datetime.datetime.strptime(date_part, log_format)
                    
                    if src_first_date is None:
                        src_first_date = log_date
                    src_last_date = log_date
                    
                    if target_start <= log_date <= target_end:
                        keep_block = True
                        current_log_date = log_date
                        if res_first_date is None:
                            res_first_date = log_date
                        res_last_date = log_date
                    else:
                        keep_block = False
                        current_log_date = None
                except ValueError:
                    pass

                if keep_block:
                    outfile.write(line)
                    lines_saved += 1
                    
                    found_errors = error_pattern.findall(line)
                    for err in found_errors:
                        if err not in error_stats:
                            error_stats[err] = {
                                "count": 0, 
                                "first": current_log_date, 
                                "last": current_log_date,
                                "example": line.strip()
                            }
                        
                        error_stats[err]["count"] += 1
                        if current_log_date:
                            error_stats[err]["last"] = current_log_date

    # Helper for date difference
    def get_diff(d1, d2):
        if d1 and d2:
            diff = d2 - d1
            return f"{diff.days}d {diff.seconds//3600}h {(diff.seconds//60)%60}m"
        return "N/A"

    # 3. SAVE ANALYSIS TO FILE
    with open(analysis_file, 'w', encoding='utf-8') as af:
        af.write(f"ERROR ANALYSIS REPORT\nRun Date: {current_run_time}\n")
        af.write(f"Source: {abs_input_path}\n")
        af.write(f"Filtered Range: {start_date_str} to {end_date_str}\n")
        af.write("="*140 + "\n")
        # Added "Duration" as the penultimate column
        af.write(f"{'Error Code':<15} | {'Count':<10} | {'First Appearance':<25} | {'Last Appearance':<25} | {'Duration':<20} | {'Example Line'}\n")
        af.write("-" * 140 + "\n")
        
        sorted_errors = sorted(error_stats.items(), key=lambda x: x[1]['count'], reverse=True)
        
        for code, data in sorted_errors:
            first = data['first'].strftime('%Y-%m-%d %H:%M:%S') if data['first'] else "N/A"
            last = data['last'].strftime('%Y-%m-%d %H:%M:%S') if data['last'] else "N/A"
            duration = get_diff(data['first'], data['last'])
            example = data['example']
            af.write(f"{code:<15} | {data['count']:<10} | {first:<25} | {last:<25} | {duration:<20} | {example}\n")

    end_perf_time = time.time()
    duration = end_perf_time - start_perf_time
    output_size_mb = os.path.getsize(output_file) / (1024 * 1024)

    # 4. FINAL REPORT
    print("\n" + "="*80)
    print("FINAL PROCESSING REPORT")
    print("="*80)
    print(f"Source Log Path: {abs_input_path}")
    print(f"  Actual Date Range:\n    {src_first_date}\n    {src_last_date if src_last_date else 'N/A'}")
    print(f"  Date Difference: {get_diff(src_first_date, src_last_date)}")
    print(f"  Original Size:   {input_size_mb:.2f} MB")
    print("-" * 40)
    print(f"Result Log Path:   {abs_output_path}")
    print(f"  Actual Date Range:\n    {res_first_date}\n    {res_last_date if res_last_date else 'N/A'}")
    print(f"  Date Difference: {get_diff(res_first_date, res_last_date)}")
    print(f"  Saved Lines:     {lines_saved}")
    print(f"  Result Size:     {output_size_mb:.2f} MB")
    print("-" * 40)
    print(f"Analysis saved to: {abs_analysis_path}")
    print(f"Actual Execution Time: {duration:.2f} sec.")
    print("="*80 + "\n")

# --- SETTINGS ---
input_filename = 'alert_db1_100k.log'
output_filename = input_filename + '_cutted_date.txt'

start = '2026-11-25 00:00:00' 
end   = '2026-11-25 23:59:59'

crop_log_by_date(input_filename, output_filename, start, end)
