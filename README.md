# Goblinomics

Goblinomics is a World of Warcraft Forever addon for comparing auction prices, finding potential flips and planning individual purchases and sales. Its built-in scanner supports **US PvP Alliance**. Auctionator and FojjiCore are optional.

## Install

1. Download [goblinomics-v2.3.0.zip](https://github.com/ajsantosini/Goblinomics/releases/download/v2.3.0/goblinomics-v2.3.0.zip).
2. Extract the **ForeverGoldLab** folder into `_forever_/Interface/AddOns/`. Keep that folder name when upgrading so WoW retains your history.
3. Restart the game and enable **Goblinomics**. Version 2.3.0 adds a file to the addon manifest.

## First scan

Open the auction house and wait for any other scan to finish. Click **Scan AH** once. The button shows progress and then the 15-minute cooldown. Open **Goblinomics** for the watchlist or **Find deals** for the market view. New items may need several days of observations before a recommendation appears.

If an item variant disappears during verification, Goblinomics checks the affected rows once more using the same scan. If it still cannot verify the variant, it skips all stacks of that item. Use `/gob status` to see how many items were skipped. A confirmed change to a listing still stops the scan.

## Check a price

Broad scans flag potential deals. Select a watchlist item and choose **Verify** or type `/gob verify 12365` to check Dense Stone. For a craft, **Verify input** checks only the material. Confirm the output price separately. Each click or command sends one search. You can check an item during the full-scan cooldown.

Only a complete check can show **Buy**. Leave other searches idle until it finishes. Listings must fit on the first page and exclude your account's auctions. If the reply is partial, check the item manually. An item check expires after 60 seconds or sooner if the listings change. A new search for that item can close the guide. Compare the price, quantity and total in the auction house before spending gold.

## Commands

| Command | Action |
| --- | --- |
| `/gob` | Toggle the dashboard |
| `/gob scan` | Request one listing scan at the auction house |
| `/gob verify 12365` | Check one watchlist item by ID |
| `/gob status` | Check scan status and data sources |
| `/gob market` | Review opportunities |
| `/gob buy` or `/gob sell` | Open a trade planner. Optionally append an item ID |
| `/gob export` | Copy local price history in tab-separated format |

`/goblinomics` and `/fgl` are aliases. Opening a view does not start a scan. Search, verify prices and quantities, and complete each trade yourself in the auction house. Listed prices do not establish that an item sold.

## Data and source

Goblinomics stores scan history locally in WoW's `ForeverGoldLabDB` SavedVariables. Item checks stay in memory. It can also read completed Auctionator scans and price updates from FojjiCore. The addon does not upload your data.

The [addon folder](ForeverGoldLab/) contains the complete Lua source and manifest. The installable ZIP contains those same files. This is an independent community project.
