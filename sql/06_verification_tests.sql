/*
===============================================================================
  Project 2 : Supply Chain & Inventory Optimization (MS SQL Server)
  File      : sql/06_verification_tests.sql
  Purpose   : Smoke checks for row counts, views, scalar/table-valued
              functions, stored procedure alert generation, and trigger.
===============================================================================
*/

USE SupplyChainAnalyticsDB;
GO

-- 1. Verify table row counts
SELECT 'scm.Suppliers'       AS TableName, COUNT(*) AS RowCountVal FROM scm.Suppliers
UNION ALL SELECT 'scm.Warehouses',      COUNT(*) FROM scm.Warehouses
UNION ALL SELECT 'scm.Products',        COUNT(*) FROM scm.Products
UNION ALL SELECT 'scm.PurchaseOrders',  COUNT(*) FROM scm.PurchaseOrders
UNION ALL SELECT 'scm.InventoryLevels', COUNT(*) FROM scm.InventoryLevels
UNION ALL SELECT 'scm.CustomerOrders',  COUNT(*) FROM scm.CustomerOrders
UNION ALL SELECT 'scm.OrderItems',      COUNT(*) FROM scm.OrderItems;
GO

-- 2. Verify Inventory Health View (Stock Health breakdown)
SELECT
    StockHealthStatus,
    COUNT(*) AS WarehouseSkuPairs,
    SUM(StockCostValue) AS TotalCostValue
FROM analytics.vw_InventoryHealthOverview
GROUP BY StockHealthStatus;
GO

-- 3. Verify Supplier Scorecard View
SELECT *
FROM analytics.vw_SupplierScorecard
ORDER BY OTIF_Pct DESC;
GO

-- 4. Verify Scalar Function & Table-Valued Function
SELECT
    WarehouseID,
    ProductID,
    AvailableQty,
    analytics.fn_GetDaysOfSupply(WarehouseID, ProductID) AS EstDaysOfSupply
FROM scm.InventoryLevels
WHERE SnapshotDate = '2026-11-30'
  AND WarehouseID = 1
  AND ProductID BETWEEN 101 AND 105;

SELECT * FROM analytics.fn_TopProductsByWarehouse(1, 5);
GO

-- 5. Execute Stored Procedure and inspect generated Reorder Alerts
EXEC analytics.usp_GenerateReorderAlerts @TargetDaysCover = 30;

SELECT TOP (15)
    a.AlertID,
    w.WarehouseCode,
    p.SKU,
    a.OnHandQty,
    a.ReorderPoint,
    a.SuggestedOrderQty,
    a.AlertSeverity,
    a.CreatedAt
FROM analytics.ReorderAlerts AS a
JOIN scm.Warehouses AS w ON w.WarehouseID = a.WarehouseID
JOIN scm.Products   AS p ON p.ProductID   = a.ProductID
ORDER BY a.AlertID DESC;
GO
