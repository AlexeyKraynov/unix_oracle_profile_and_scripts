-- 2018.01.09 AKraynov Linux sql logon script

SET NEWPAGE NONE
--set echo off
set trimout on
set linesize 300
alter session set nls_date_format='YYYY.MM.DD HH24:MI:SS DY';

--show sga
column res heading 'Resource Type' format 999
column id1 format 9999990
column id2 format 9999990
column locking heading 'Lock Held/Lock Requested' format a40
column lmode heading 'Lock Held' format a20
column request heading 'Lock Requested' format a20
column serial# format 99999
column DB_Gb format 999,999.0
column SGA_Gb format 999,999.0
column SGA_PGA_Mb format 999,999.0
column username  format a10  heading "Username"
column db_name  format a10
column platform_name  format a10
column sid  format a10
column version  format a12
column db_name  format a10
column instance_name  format a20
column host_name  format a20
column startup_time  format a23
column metric  format a25
column terminal heading Term format a6
column tab format a30 heading "Table Name"

select
--sysdate,
substr(host_name,0,20)||'/'||
--(select substr(name,0,10) from v$database) ||' '||
substr(instance_name,0,12) as instance_name,
(select open_mode from v$database) as open_mode,
version as version,
(select substr(platform_name,0,10) from v$database) as platform_name
--sys_context('USERENV','SID') SID,
,startup_time,
(select round(sum(bytes/1024/1024/1024),3) from v$datafile) DB_Gb,
--(select round(max(value)/1024/1024/1024,3) as SGA_mb from v$parameter where (name like '%sga%' or name like '%cach%') and ISDEFAULT='FALSE') as SGA_Gb
(select round((sga+pga)/1024/1024) as "SGA_PGA_Gb" from (select sum(value) sga from v$sga),(select sum(pga_used_mem) pga from v$process)) as SGA_PGA_Mb
from v$instance;
