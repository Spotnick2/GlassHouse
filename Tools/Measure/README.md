# Sizing the price database

How the numbers in `docs/PLAN.md` ("Measured") were taken, from the owner's own Auctionator saved
prices: a real Forever auction house, scanned by Auctionator. Nothing here ships (`Tools` is in
`.pkgmeta`'s ignore list), and no saved data is committed.

```powershell
$lua = 'C:\Program Files (x86)\Lua\5.1\lua.exe'
$sv  = 'C:\Program Files (x86)\World of Warcraft\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\Auctionator.lua'
$out = '<a scratch folder>'
& $lua Tools\Measure\extract_auctionator.lua $sv "$out\db"          # the CBOR chunks, one file each
python -I Tools\Measure\auctionator_db.py stats  "$out\db"           # keys per partition, history depth
python -I Tools\Measure\auctionator_db.py export "$out\db" "$out\prices.tsv"
& $lua Tools\Measure\membench.lua "$out\prices.tsv"                  # memory of each candidate layout
```

The Lua interpreter here is 32-bit, so these are relative sizes. The client's own numbers come
from the milestone-1 probe (`UpdateAddOnMemoryUsage`), which is what the design is checked
against.
