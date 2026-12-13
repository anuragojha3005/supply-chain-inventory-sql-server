# Supply Chain & Inventory Optimization Analytics (MS SQL Server)

An intermediate-level **Microsoft SQL Server (T-SQL)** analytical database project modeling procurement, multi-warehouse inventory snapshots, order fulfillment SLAs, ABC-XYZ Pareto segmentation, and automated replenishment alerts.

---

## Business Problem & Objectives

Supply chain teams must balance working capital tied up in excess inventory against the revenue loss of stockouts and late deliveries. This project builds `SupplyChainAnalyticsDB` to answer operational questions across procurement, warehousing, and fulfillment:

1. **ABC-XYZ Inventory Segmentation:** Which SKUs drive `80%` of revenue (Class `A`) and exhibit stable (`X`) vs. volatile (`Y`/`Z`) monthly demand?
2. **Supplier OTIF & Lead-Time Variance:** Which vendors meet contractual lead times with `100%` On-Time In-Full (OTIF) delivery, and which introduce multi-day delays?
3. **Stockout Risk & Days of Supply (DOS):** Based on trailing 60-day daily demand, which warehouse-SKU pairs will run out of stock before replenishment arrives?
4. **Carrier SLA & P90 Tail Latency:** How do shipping carriers compare on average transit days, `P90` delivery time, and on-time SLA compliance?
5. **Dead Stock Working Capital:** Which products have gone `90+` days without a sale while still tying up capital on warehouse shelves?
6. **Automated Replenishment Governance:** How can triggers and stored procedures automatically generate prioritized `CRITICAL` / `HIGH` reorder alerts?

---

## Database Architecture (`SupplyChainAnalyticsDB`)

The database uses `scm` for core operational tables and `analytics` for views, functions, stored procedures, and reorder alerts.

```mermaid
erDiagram
    SUPPLIERS ||--o{ PURCHASE_ORDERS : "fulfills"
    WAREHOUSES ||--o{ PURCHASE_ORDERS : "receives"
    PRODUCTS ||--o{ PURCHASE_ORDERS : "procures"
    WAREHOUSES ||--o{ INVENTORY_LEVELS : "stores"
    PRODUCTS ||--o{ INVENTORY_LEVELS : "tracks"
    WAREHOUSES ||--o{ CUSTOMER_ORDERS : "ships"
    CUSTOMER_ORDERS ||--o{ ORDER_ITEMS : "contains"
    PRODUCTS ||--o{ ORDER_ITEMS : "sells"

    SUPPLIERS {
        int SupplierID PK
        varchar SupplierCode
        varchar SupplierName
        smallint ContractLeadTimeDays
        decimal ReliabilityRating
    }
    WAREHOUSES {
        int WarehouseID PK
        varchar WarehouseCode
        varchar WarehouseName
        varchar Region
        int CapacityUnits
    }
    PRODUCTS {
        int ProductID PK
        varchar SKU
        varchar Category
        decimal UnitCost
        decimal UnitPrice
        int ReorderPoint
        int SafetyStock
    }
    PURCHASE_ORDERS {
        int POID PK
        int SupplierID FK
        int WarehouseID FK
        int ProductID FK
        date ExpectedDeliveryDate
        date ActualDeliveryDate
        int OrderedQty
        int ReceivedQty
        varchar POStatus
    }
    INVENTORY_LEVELS {
        int InventoryID PK
        int WarehouseID FK
        int ProductID FK
        date SnapshotDate
        int OnHandQty
        int AvailableQty "Computed PERSISTED"
    }
    CUSTOMER_ORDERS {
        int OrderID PK
        int WarehouseID FK
        date OrderDate
        date PromisedDeliveryDate
        date DeliveredDate
        varchar OrderStatus
        varchar ShippingCarrier
    }
    ORDER_ITEMS {
        bigint OrderItemID PK
        int OrderID FK
        int ProductID FK
        int Quantity
        decimal LineRevenue "Computed PERSISTED"
    }
```

---

## Intermediate T-SQL Techniques Demonstrated

| Technique | Where Used | Purpose |
| :--- | :--- | :--- |
| **Persisted Computed Columns & Check Constraints** | `sql/01_schema_setup.sql` | Automatic `AvailableQty` (`OnHandQty - ReservedQty - DamagedQty`) and `LineRevenue` calculations with allocation integrity checks. |
| **Set-Based Tally Data Generation** | `sql/02_seed_data.sql` | Deterministic synthetic dataset (`12` suppliers, `5` warehouses, `60` SKUs, `450` POs, `600` inventory snapshots, `1,200` orders, `2,400` order items). |
| **Regional & Warehouse `ROLLUP`** | `sql/03_exploratory_kpis.sql` | Multi-warehouse cost vs. retail inventory valuation and category gross margin analysis. |
| **ABC-XYZ Pareto Windowing (`SUM() OVER`, `STDEV`)** | `sql/04_intermediate_analytics.sql` | Cumulative revenue percentage (`80/15/5`) paired with coefficient of variation (`CV`) demand stability scoring. |
| **Supplier OTIF & `DENSE_RANK()`** | `sql/04_intermediate_analytics.sql` | Measures contractual vs. actual lead-time variance, `FillRatePct`, and `OTIF_Pct` across `450` POs. |
| **`PERCENTILE_CONT(0.90)` Tail Latency** | `sql/04_intermediate_analytics.sql` | Evaluates carrier `P90` delivery transit days alongside on-time SLA performance. |
| **Rolling 3M Trend & `LAG()` MoM Growth** | `sql/04_intermediate_analytics.sql` | Smooths monthly sales seasonality via `ROWS BETWEEN 2 PRECEDING AND CURRENT ROW`. |
| **Recursive CTE Calendar Spine** | `sql/04_intermediate_analytics.sql` | Builds a continuous 30-day date spine (`2026-11-01` to `2026-11-30`) so zero-order days are accurately weighted in 7-day rolling demand. |
| **Views, Scalar & Inline TVFs** | `sql/05_programmability_objects.sql` | `fn_GetDaysOfSupply`, `fn_TopProductsByWarehouse`, `vw_InventoryHealthOverview`, and `vw_SupplierScorecard`. |
| **Stored Procedure (`TRY...CATCH`) & Trigger** | `sql/05_programmability_objects.sql` | `usp_GenerateReorderAlerts` computes target-days-cover order quantities; `trg_AutoFlagLowStock` flags low-stock inventory updates automatically. |

---

## Verified Key Metrics (Observed on SQL Server 2025 Express)

- **Scale:** `12` suppliers · `5` warehouses · `60` SKUs · `450` purchase orders · `600` inventory snapshots · `1,200` orders · `2,400` order line items
- **Inventory Valuation (2026-11-30):** `87,241` total on-hand units (`78,721` available) valued at `232,021,905.00` at cost (`322,106,234.95` retail)
- **Fulfillment & Sales:** `179,054,845.93` gross sales revenue with `91.31%` overall On-Time Delivery SLA across carriers
- **Inventory Health Split:** `32` CRITICAL warehouse-SKU pairs (`<= SafetyStock`), `61` LOW_STOCK pairs (`<= ReorderPoint`), and `207` HEALTHY pairs
- **Automated Replenishment:** `usp_GenerateReorderAlerts @TargetDaysCover = 30` generated `93` prioritized reorder alerts into `analytics.ReorderAlerts`

---

## Project Structure

```text
supply-chain-inventory-sql-server/
├── README.md
├── .gitignore
└── sql/
    ├── 01_schema_setup.sql
    ├── 02_seed_data.sql
    ├── 03_exploratory_kpis.sql
    ├── 04_intermediate_analytics.sql
    ├── 05_programmability_objects.sql
    └── 06_verification_tests.sql
```

---

## How to Run Locally (SSMS or `sqlcmd`)

Run the scripts in numerical order (`01` through `06`) against Microsoft SQL Server:

```powershell
# Using sqlcmd against local SQL Server Express
foreach ($file in @(
    "01_schema_setup.sql",
    "02_seed_data.sql",
    "03_exploratory_kpis.sql",
    "04_intermediate_analytics.sql",
    "05_programmability_objects.sql",
    "06_verification_tests.sql"
)) {
    sqlcmd -S ".\SQLEXPRESS" -E -C -b -i ".\sql\$file"
}
```

Or open each `.sql` file in **SQL Server Management Studio (SSMS)** / **Azure Data Studio** and execute `01` through `06` sequentially.
