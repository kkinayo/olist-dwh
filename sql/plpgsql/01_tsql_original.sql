/*
  REFERENCE ONLY (MS SQL Server / T-SQL). Not executed in this project.
  A typical reporting procedure in the style I wrote on SQL Server:
  temp table -> window functions -> delete + insert of one period in a transaction -> reconciliation check.
  The PostgreSQL version is 02_sp_build_seller_monthly.sql.
*/
CREATE OR ALTER PROCEDURE reporting.usp_build_seller_monthly
    @month DATE
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @month_start DATE = DATEFROMPARTS(YEAR(@month), MONTH(@month), 1);
    DECLARE @month_end   DATE = DATEADD(MONTH, 1, @month_start);
    DECLARE @src_revenue DECIMAL(14, 2), @tgt_revenue DECIMAL(14, 2);

    IF OBJECT_ID('tempdb..#seller_month') IS NOT NULL DROP TABLE #seller_month;

    SELECT  oi.seller_id,
            s.seller_state,
            COUNT(DISTINCT oi.order_id)         AS orders_cnt,
            COUNT(*)                            AS items_cnt,
            CAST(SUM(oi.price) AS DECIMAL(14,2))         AS revenue,
            CAST(SUM(oi.freight_value) AS DECIMAL(14,2)) AS freight
    INTO    #seller_month
    FROM    raw.order_items oi
    JOIN    raw.orders  o ON o.order_id  = oi.order_id
    JOIN    raw.sellers s ON s.seller_id = oi.seller_id
    WHERE   o.order_purchase_timestamp >= @month_start
      AND   o.order_purchase_timestamp <  @month_end
      AND   o.order_status NOT IN ('canceled', 'unavailable')
    GROUP BY oi.seller_id, s.seller_state;

    IF @@ROWCOUNT = 0
    BEGIN
        PRINT CONCAT('No data for ', @month_start);
        RETURN;
    END;

    SELECT @src_revenue = SUM(revenue) FROM #seller_month;

    BEGIN TRY
        BEGIN TRAN;

        DELETE FROM reporting.seller_monthly_sales WHERE month_start = @month_start;

        INSERT INTO reporting.seller_monthly_sales
              (month_start, seller_id, seller_state, orders_cnt, items_cnt, revenue, freight,
               rank_in_state, share_in_state, cumulative_share_in_state)
        SELECT @month_start, seller_id, seller_state, orders_cnt, items_cnt, revenue, freight,
               RANK() OVER (PARTITION BY seller_state ORDER BY revenue DESC),
               revenue / NULLIF(SUM(revenue) OVER (PARTITION BY seller_state), 0),
               SUM(revenue) OVER (PARTITION BY seller_state ORDER BY revenue DESC, seller_id
                                  ROWS UNBOUNDED PRECEDING)
                 / NULLIF(SUM(revenue) OVER (PARTITION BY seller_state), 0)
        FROM   #seller_month;

        SELECT @tgt_revenue = SUM(revenue)
        FROM   reporting.seller_monthly_sales
        WHERE  month_start = @month_start;

        IF ISNULL(@tgt_revenue, 0) <> @src_revenue
            THROW 50001, 'Reconciliation failed: target revenue <> source revenue', 1;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH;
END;
