# Goblinomics

Goblinomics is a World of Warcraft Forever addon for comparing auction prices, finding potential flips and planning individual purchases and sales. Its built-in scanner supports **US PvP Alliance**. Auctionator and FojjiCore are optional.

## Install

1. Download `goblinomics-v2.2.3.zip` from [Releases](https://github.com/ajsantosini/Goblinomics/releases).
2. Extract the **ForeverGoldLab** folder into `_forever_/Interface/AddOns/`. Check that `ForeverGoldLab/ForeverGoldLab.toc` sits directly inside the AddOns directory.
3. Start the client and enable **Goblinomics**. When upgrading an existing installation, keep the same folder name so WoW retains your history. Use `/reload` after replacing the files.

## First scan

Open the auction house and wait for any other scan to finish. Click **Scan AH** once. The button shows progress and then the 15-minute cooldown. Open **Goblinomics** for the watchlist or **Find deals** for the market view. New items may need several days of observations before a recommendation appears.

If an item variant disappears during verification, Goblinomics checks the affected rows once more using the same scan. If it still cannot verify the variant, it skips all stacks of that item. Use `/gob status` to see how many items were skipped. A confirmed change to a listing still stops the scan.

| Command | Action |
| --- | --- |
| `/gob` | Toggle the dashboard |
| `/gob scan` | Request one listing scan at the auction house |
| `/gob status` | Check scan status and data sources |
| `/gob market` | Review opportunities |
| `/gob buy` or `/gob sell` | Open a trade planner. Optionally append an item ID |
| `/gob export` | Copy local price history in tab-separated format |

`/goblinomics` and `/fgl` are aliases. Opening a view does not start a scan. Search, verify prices and quantities, and complete each trade yourself in the auction house. Listed prices do not establish that an item sold.

## Data and source

Goblinomics stores observations locally in WoW's `ForeverGoldLabDB` SavedVariables. It can also read completed Auctionator scans and price updates from FojjiCore. The addon does not upload your data.

The [addon folder](ForeverGoldLab/) contains the complete Lua source and manifest. The installable ZIP contains those same files. This is an independent community project.
