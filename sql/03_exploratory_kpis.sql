/*
===============================================================================
  Project 2 : Supply Chain & Inventory Optimization (MS SQL Server)
  File      : sql/03_exploratory_kpis.sql
  Purpose   : Core supply chain KPIs: inventory valuation, warehouse capacity
              utilization, regional rollups, and category sales/return metrics.
===============================================================================
*/

USE SupplyChainAnalyticsDB;
GO

-- 1. Executive Supply Chain Snapshot (Latest Inventory Date: 2026-11-30)
WITH LatestSnapshot AS (
    SELECT MAX(SnapshotDate) AS MaxDate FROM scm.InventoryLevels
)
SELECT
    (SELECT COUNT(*) FROM scm.Products)                                      AS ActiveSKUs,
    (SELECT COUNT(*) FROM scm.Warehouses)                                    AS WarehouseCount,
    (SELECT SUM(i.OnHandQty)
     FROM scm.InventoryLevels AS i
     CROSS JOIN LatestSnapshot AS ls
     WHERE i.SnapshotDate = ls.MaxDate)                                      AS TotalOnHandUnits,
    (SELECT SUM(i.OnHandQty * p.UnitCost)
     FROM scm.InventoryLevels AS i
     JOIN scm.Products AS p ON p.ProductID = i.ProductID
     CROSS JOIN LatestSnapshot AS ls
     WHERE i.SnapshotDate = ls.MaxDate)                                      AS InventoryCostValue,
    (SELECT SUM(oi.LineRevenue)
     FROM scm.OrderItems AS oi
     JOIN scm.CustomerOrders AS o ON o.OrderID = oi.OrderID
     WHERE o.OrderStatus <> 'Cancelled')                                     AS GrossSalesRevenue,
    (SELECT CAST(
        100.0 * SUM(CASE WHEN o.OrderStatus = 'Delivered' AND o.DeliveredDate <= o.PromisedDeliveryDate THEN 1 ELSE 0 END)
        / NULLIF(SUM(CASE WHEN o.OrderStatus = 'Delivered' THEN 1 ELSE 0 END), 0)
        AS DECIMAL(5,2))
     FROM scm.CustomerOrders AS o)                                           AS OnTimeDeliveryPct;
GO

-- 2. Regional & Warehouse Inventory Valuation & Utilization (ROLLUP)
WITH LatestInv AS (
    SELECT i.*
    FROM scm.InventoryLevels AS i
    WHERE i.SnapshotDate = (SELECT MAX(SnapshotDate) FROM scm.InventoryLevels)
)
SELECT
    COALESCE(w.Region, 'ALL REGIONS')                 AS Region,
    COALESCE(w.WarehouseName, 'Region Subtotal')      AS WarehouseName,
    SUM(li.OnHandQty)                                 AS TotalOnHandUnits,
    SUM(li.AvailableQty)                              AS TotalAvailableUnits,
    SUM(li.DamagedQty)                                AS DamagedUnits,
    SUM(li.OnHandQty * p.UnitCost)                    AS CostValuation,
    SUM(li.OnHandQty * p.UnitPrice)                   AS RetailValuation,
    CAST(
        100.0 * SUM(li.OnHandQty) / NULLIF(MAX(w.CapacityUnits), 0)
        AS DECIMAL(6,2)
    )                                                 AS SampledCapacityUsedPct
FROM LatestInv AS li
JOIN scm.Warehouses AS w ON w.WarehouseID = li.WarehouseID
JOIN scm.Products   AS p ON p.ProductID   = li.ProductID
GROUP BY ROLLUP (w.Region, w.WarehouseName)
ORDER BY
    CASE WHEN w.Region IS NULL THEN 1 ELSE 0 END,
    w.Region,
    CASE WHEN w.WarehouseName IS NULL THEN 1 ELSE 0 END,
    CostValuation DESC;
GO

-- 3. Product Category Revenue, Gross Margin & Return Rate
SELECT
    p.Category,
    COUNT(DISTINCT oi.OrderID)                        AS OrderCount,
    SUM(oi.Quantity)                                  AS UnitsSold,
    SUM(oi.LineRevenue)                               AS TotalRevenue,
    SUM(oi.Quantity * p.UnitCost)                     AS TotalCOGS,
    SUM(oi.LineRevenue - (oi.Quantity * p.UnitCost))  AS GrossProfit,
    CAST(
        100.0 * SUM(oi.LineRevenue - (oi.Quantity * p.UnitCost)) / NULLIF(SUM(oi.LineRevenue), 0)
        AS DECIMAL(5,2)
    )                                                 AS GrossMarginPct,
    CAST(
        100.0 * SUM(CASE WHEN o.OrderStatus = 'Returned' THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0)
        AS DECIMAL(5,2)
    )                                                 AS LineReturnRatePct
FROM scm.OrderItems AS oi
JOIN scm.CustomerOrders AS o ON o.OrderID   = oi.OrderID
JOIN scm.Products       AS p ON p.ProductID = oi.ProductID
WHERE o.OrderStatus <> 'Cancelled'
GROUP BY p.Category
ORDER BY TotalRevenue DESC;
GO
