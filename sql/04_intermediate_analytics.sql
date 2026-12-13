/*
===============================================================================
  Project 2 : Supply Chain & Inventory Optimization (MS SQL Server)
  File      : sql/04_intermediate_analytics.sql
  Purpose   : Intermediate T-SQL analytics: ABC-XYZ Pareto Segmentation,
              Supplier OTIF & Lead-Time Variance, Stockout Days-of-Supply,
              Carrier P90 SLA, Dead Stock Aging, Rolling 3M Demand, and
              Recursive Date Spine gap-filling.
===============================================================================
*/

USE SupplyChainAnalyticsDB;
GO

/* ===========================================================================
   Q1. ABC-XYZ Inventory Segmentation (Pareto Revenue + Demand Volatility)
   Business Question: Which SKUs drive 80% of revenue (Class A) and have
   stable vs. erratic monthly demand (X/Y/Z) to tailor safety stock policy?
   =========================================================================== */
WITH MonthlySkuDemand AS (
    SELECT
        p.ProductID,
        p.SKU,
        p.ProductName,
        p.Category,
        DATEFROMPARTS(YEAR(o.OrderDate), MONTH(o.OrderDate), 1) AS SalesMonth,
        SUM(oi.Quantity)    AS MonthlyUnits,
        SUM(oi.LineRevenue) AS MonthlyRevenue
    FROM scm.OrderItems AS oi
    JOIN scm.CustomerOrders AS o ON o.OrderID   = oi.OrderID
    JOIN scm.Products       AS p ON p.ProductID = oi.ProductID
    WHERE o.OrderStatus NOT IN ('Cancelled', 'Returned')
    GROUP BY
        p.ProductID, p.SKU, p.ProductName, p.Category,
        DATEFROMPARTS(YEAR(o.OrderDate), MONTH(o.OrderDate), 1)
),
SkuStats AS (
    SELECT
        ProductID,
        SKU,
        ProductName,
        Category,
        SUM(MonthlyUnits)   AS TotalUnitsSold,
        SUM(MonthlyRevenue) AS TotalRevenue,
        AVG(MonthlyUnits * 1.0)   AS AvgMonthlyUnits,
        STDEV(MonthlyUnits * 1.0) AS StdMonthlyUnits
    FROM MonthlySkuDemand
    GROUP BY ProductID, SKU, ProductName, Category
),
ParetoCalc AS (
    SELECT
        *,
        SUM(TotalRevenue) OVER () AS PortfolioRevenue,
        SUM(TotalRevenue) OVER (
            ORDER BY TotalRevenue DESC, ProductID
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS CumulativeRevenue,
        CAST(
            COALESCE(StdMonthlyUnits / NULLIF(AvgMonthlyUnits, 0), 0)
            AS DECIMAL(6,2)
        ) AS DemandCV
    FROM SkuStats
)
SELECT TOP (25)
    SKU,
    ProductName,
    Category,
    TotalUnitsSold,
    TotalRevenue,
    CAST(100.0 * CumulativeRevenue / NULLIF(PortfolioRevenue, 0) AS DECIMAL(5,2)) AS CumulativeRevPct,
    DemandCV,
    CASE
        WHEN (100.0 * CumulativeRevenue / NULLIF(PortfolioRevenue, 0)) <= 80.0 THEN 'A'
        WHEN (100.0 * CumulativeRevenue / NULLIF(PortfolioRevenue, 0)) <= 95.0 THEN 'B'
        ELSE 'C'
    END
    + '-' +
    CASE
        WHEN DemandCV <= 0.35 THEN 'X'
        WHEN DemandCV <= 0.65 THEN 'Y'
        ELSE 'Z'
    END AS ABC_XYZ_Segment
FROM ParetoCalc
ORDER BY TotalRevenue DESC;
GO

/* ===========================================================================
   Q2. Supplier OTIF Scorecard & Lead-Time Variance Ranking
   Business Question: Which suppliers consistently miss contractual lead times
   or deliver short quantities, and how do they rank overall?
   =========================================================================== */
WITH SupplierPerf AS (
    SELECT
        s.SupplierID,
        s.SupplierCode,
        s.SupplierName,
        s.Country,
        s.ContractLeadTimeDays,
        COUNT(*) AS CompletedPOs,
        SUM(po.OrderedQty)  AS TotalOrderedQty,
        SUM(po.ReceivedQty) AS TotalReceivedQty,
        CAST(AVG(DATEDIFF(DAY, po.OrderDate, po.ActualDeliveryDate) * 1.0) AS DECIMAL(6,2)) AS AvgActualLeadDays,
        CAST(STDEV(DATEDIFF(DAY, po.OrderDate, po.ActualDeliveryDate) * 1.0) AS DECIMAL(6,2)) AS LeadTimeStdDev,
        CAST(
            100.0 * SUM(
                CASE
                    WHEN po.ActualDeliveryDate <= po.ExpectedDeliveryDate
                     AND po.ReceivedQty >= po.OrderedQty
                    THEN 1 ELSE 0
                END
            ) / NULLIF(COUNT(*), 0)
            AS DECIMAL(5,2)
        ) AS OTIF_Pct,
        CAST(100.0 * SUM(po.ReceivedQty) / NULLIF(SUM(po.OrderedQty), 0) AS DECIMAL(5,2)) AS FillRatePct
    FROM scm.PurchaseOrders AS po
    JOIN scm.Suppliers AS s ON s.SupplierID = po.SupplierID
    WHERE po.POStatus IN ('Received', 'Delayed')
      AND po.ActualDeliveryDate IS NOT NULL
    GROUP BY
        s.SupplierID, s.SupplierCode, s.SupplierName, s.Country, s.ContractLeadTimeDays
)
SELECT
    DENSE_RANK() OVER (ORDER BY OTIF_Pct DESC, FillRatePct DESC) AS SupplierRank,
    SupplierCode,
    SupplierName,
    Country,
    CompletedPOs,
    ContractLeadTimeDays,
    AvgActualLeadDays,
    CAST(AvgActualLeadDays - ContractLeadTimeDays AS DECIMAL(6,2)) AS LeadTimeVarianceDays,
    LeadTimeStdDev,
    FillRatePct,
    OTIF_Pct
FROM SupplierPerf
ORDER BY SupplierRank;
GO

/* ===========================================================================
   Q3. Stockout Risk & Days-of-Supply (DOS) Estimation per Warehouse-SKU
   Business Question: Based on trailing 60-day daily demand, which warehouse-SKU
   pairs will stock out before a standard replenishment order can arrive?
   =========================================================================== */
WITH LatestSnapshot AS (
    SELECT MAX(SnapshotDate) AS MaxDate FROM scm.InventoryLevels
),
TrailingDemand AS (
    SELECT
        o.WarehouseID,
        oi.ProductID,
        SUM(oi.Quantity) AS UnitsSoldLast60Days,
        CAST(SUM(oi.Quantity) / 60.0 AS DECIMAL(10,2)) AS AvgDailyDemand
    FROM scm.OrderItems AS oi
    JOIN scm.CustomerOrders AS o ON o.OrderID = oi.OrderID
    CROSS JOIN LatestSnapshot AS ls
    WHERE o.OrderStatus NOT IN ('Cancelled', 'Returned')
      AND o.OrderDate > DATEADD(DAY, -60, ls.MaxDate)
      AND o.OrderDate <= ls.MaxDate
    GROUP BY o.WarehouseID, oi.ProductID
),
RiskCalc AS (
    SELECT
        w.WarehouseCode,
        w.WarehouseName,
        p.SKU,
        p.ProductName,
        p.StandardLeadTimeDays,
        p.ReorderPoint,
        i.AvailableQty,
        COALESCE(td.AvgDailyDemand, 0.00) AS AvgDailyDemand,
        CASE
            WHEN COALESCE(td.AvgDailyDemand, 0) > 0
                THEN CAST(i.AvailableQty / td.AvgDailyDemand AS DECIMAL(8,1))
            ELSE 999.9
        END AS EstDaysOfSupply
    FROM scm.InventoryLevels AS i
    CROSS JOIN LatestSnapshot AS ls
    JOIN scm.Warehouses AS w ON w.WarehouseID = i.WarehouseID
    JOIN scm.Products   AS p ON p.ProductID   = i.ProductID
    LEFT JOIN TrailingDemand AS td
        ON td.WarehouseID = i.WarehouseID AND td.ProductID = i.ProductID
    WHERE i.SnapshotDate = ls.MaxDate
)
SELECT TOP (25)
    WarehouseCode,
    SKU,
    ProductName,
    AvailableQty,
    ReorderPoint,
    AvgDailyDemand,
    EstDaysOfSupply,
    StandardLeadTimeDays,
    CASE
        WHEN EstDaysOfSupply < StandardLeadTimeDays THEN 'CRITICAL: Stockout Before Lead Time'
        WHEN AvailableQty <= ReorderPoint           THEN 'HIGH: Below Reorder Point'
        ELSE 'OK'
    END AS ReplenishmentStatus
FROM RiskCalc
WHERE EstDaysOfSupply < StandardLeadTimeDays
   OR AvailableQty <= ReorderPoint
ORDER BY EstDaysOfSupply ASC, AvailableQty ASC;
GO

/* ===========================================================================
   Q4. Shipping Carrier SLA & P90 Delivery Time (PERCENTILE_CONT)
   Business Question: Which carriers have the worst tail-latency (P90 transit
   days) and late delivery rates across regions?
   =========================================================================== */
WITH DeliveredOrders AS (
    SELECT
        ShippingCarrier,
        Region,
        DATEDIFF(DAY, OrderDate, DeliveredDate) AS TransitDays,
        CASE WHEN DeliveredDate <= PromisedDeliveryDate THEN 1 ELSE 0 END AS IsOnTime
    FROM scm.CustomerOrders
    WHERE OrderStatus = 'Delivered'
      AND DeliveredDate IS NOT NULL
),
CarrierP90 AS (
    SELECT DISTINCT
        ShippingCarrier,
        CAST(
            PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY TransitDays)
            OVER (PARTITION BY ShippingCarrier)
            AS DECIMAL(5,2)
        ) AS P90TransitDays
    FROM DeliveredOrders
)
SELECT
    d.ShippingCarrier,
    COUNT(*)                                       AS DeliveredOrders,
    CAST(AVG(d.TransitDays * 1.0) AS DECIMAL(5,2)) AS AvgTransitDays,
    MAX(d.TransitDays)                             AS MaxTransitDays,
    p90.P90TransitDays,
    CAST(100.0 * SUM(d.IsOnTime) / NULLIF(COUNT(*), 0) AS DECIMAL(5,2)) AS OnTimeSLA_Pct
FROM DeliveredOrders AS d
JOIN CarrierP90 AS p90 ON p90.ShippingCarrier = d.ShippingCarrier
GROUP BY d.ShippingCarrier, p90.P90TransitDays
ORDER BY OnTimeSLA_Pct ASC, P90TransitDays DESC;
GO

/* ===========================================================================
   Q5. Dead Stock & Slow-Moving Inventory Working Capital Report
   Business Question: Which SKUs have had zero sales for >= 90 days despite
   holding warehouse stock, and how much capital is tied up?
   =========================================================================== */
WITH LatestSnapshot AS (
    SELECT MAX(SnapshotDate) AS MaxDate FROM scm.InventoryLevels
),
LastSaleBySku AS (
    SELECT
        oi.ProductID,
        MAX(o.OrderDate) AS LastSoldDate
    FROM scm.OrderItems AS oi
    JOIN scm.CustomerOrders AS o ON o.OrderID = oi.OrderID
    WHERE o.OrderStatus NOT IN ('Cancelled', 'Returned')
    GROUP BY oi.ProductID
),
CurrentSkuStock AS (
    SELECT
        i.ProductID,
        SUM(i.OnHandQty) AS TotalOnHandUnits
    FROM scm.InventoryLevels AS i
    CROSS JOIN LatestSnapshot AS ls
    WHERE i.SnapshotDate = ls.MaxDate
    GROUP BY i.ProductID
)
SELECT
    p.SKU,
    p.ProductName,
    p.Category,
    cs.TotalOnHandUnits,
    ls.LastSoldDate,
    DATEDIFF(DAY, ls.LastSoldDate, snap.MaxDate) AS DaysSinceLastSale,
    CAST(cs.TotalOnHandUnits * p.UnitCost AS DECIMAL(14,2)) AS TiedUpCapitalCost
FROM scm.Products AS p
CROSS JOIN LatestSnapshot AS snap
JOIN CurrentSkuStock AS cs ON cs.ProductID = p.ProductID
LEFT JOIN LastSaleBySku AS ls ON ls.ProductID = p.ProductID
WHERE ls.LastSoldDate IS NULL
   OR DATEDIFF(DAY, ls.LastSoldDate, snap.MaxDate) >= 90
ORDER BY TiedUpCapitalCost DESC;
GO

/* ===========================================================================
   Q6. Monthly Sales Velocity, MoM Growth %, & 3-Month Rolling Average
   Business Question: How has revenue trended month-over-month after smoothing
   short-term fluctuations with a 3-month rolling average?
   =========================================================================== */
WITH MonthlySales AS (
    SELECT
        DATEFROMPARTS(YEAR(o.OrderDate), MONTH(o.OrderDate), 1) AS SalesMonth,
        COUNT(DISTINCT o.OrderID) AS OrderCount,
        SUM(oi.Quantity)          AS UnitsSold,
        SUM(oi.LineRevenue)       AS MonthlyRevenue
    FROM scm.OrderItems AS oi
    JOIN scm.CustomerOrders AS o ON o.OrderID = oi.OrderID
    WHERE o.OrderStatus NOT IN ('Cancelled', 'Returned')
    GROUP BY DATEFROMPARTS(YEAR(o.OrderDate), MONTH(o.OrderDate), 1)
)
SELECT
    SalesMonth,
    OrderCount,
    UnitsSold,
    MonthlyRevenue,
    LAG(MonthlyRevenue) OVER (ORDER BY SalesMonth) AS PrevMonthRevenue,
    CAST(
        100.0 * (MonthlyRevenue - LAG(MonthlyRevenue) OVER (ORDER BY SalesMonth))
        / NULLIF(LAG(MonthlyRevenue) OVER (ORDER BY SalesMonth), 0)
        AS DECIMAL(6,2)
    ) AS MoMGrowthPct,
    CAST(
        AVG(MonthlyRevenue) OVER (
            ORDER BY SalesMonth
            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
        ) AS DECIMAL(14,2)
    ) AS Rolling3M_AvgRevenue
FROM MonthlySales
ORDER BY SalesMonth;
GO

/* ===========================================================================
   Q7. Recursive CTE: Continuous 30-Day Calendar Spine for Zero-Order Days
   Business Question: Produce a gap-free daily order series for November 2026
   so zero-sale days are properly factored into 7-day rolling demand.
   =========================================================================== */
WITH DateSpine AS (
    SELECT CAST('2026-11-01' AS DATE) AS CalDate
    UNION ALL
    SELECT DATEADD(DAY, 1, CalDate)
    FROM DateSpine
    WHERE CalDate < CAST('2026-11-30' AS DATE)
),
DailyOrders AS (
    SELECT
        o.OrderDate,
        COUNT(DISTINCT o.OrderID) AS DailyOrderCount,
        SUM(oi.Quantity)          AS DailyUnits,
        SUM(oi.LineRevenue)       AS DailyRevenue
    FROM scm.CustomerOrders AS o
    JOIN scm.OrderItems AS oi ON oi.OrderID = o.OrderID
    WHERE o.OrderStatus <> 'Cancelled'
      AND o.OrderDate BETWEEN '2026-11-01' AND '2026-11-30'
    GROUP BY o.OrderDate
)
SELECT
    ds.CalDate,
    DATENAME(WEEKDAY, ds.CalDate)       AS DayOfWeek,
    COALESCE(d.DailyOrderCount, 0)      AS Orders,
    COALESCE(d.DailyUnits, 0)           AS UnitsSold,
    COALESCE(d.DailyRevenue, 0.00)      AS Revenue,
    CAST(AVG(COALESCE(d.DailyRevenue, 0.00)) OVER (
        ORDER BY ds.CalDate
        ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
    ) AS DECIMAL(12,2))                 AS Rolling7DayAvgRevenue
FROM DateSpine AS ds
LEFT JOIN DailyOrders AS d ON d.OrderDate = ds.CalDate
ORDER BY ds.CalDate
OPTION (MAXRECURSION 60);
GO
