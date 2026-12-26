# llm/trtllm

`stop.sh` is supplied. `start.sh` is yours: you write it in module 5 (`scripts/restore.sh m5 --solution` puts a
finished copy here if you want to compare). Its interface is the one `llm/vllm/start.sh` has, because
`bench/paired.sh` calls both the same way: `--track small|real`, `--print-settings`, `--dry-run`.
