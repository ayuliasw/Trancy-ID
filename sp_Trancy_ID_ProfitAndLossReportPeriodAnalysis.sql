ALTER PROCEDURE sp_Trancy_ID_ProfitAndLossReportPeriodAnalysis
    @Period int,   
    @CompanyPK uniqueidentifier,  
    @DepartmentList varchar(8000),  
    @BranchList varchar(8000),  
    @InclZeroBal char(1),  
    @SummaryType char(20),   
    @IncludeBudget char(1),  
    @ReportType char(20),  
    @TransactionCategory varchar(100),  
    @BranchManagementCode varchar(3) = NULL,
    @AdditionalDissection varchar(10) = ''  
   
AS  
  
SET NOCOUNT ON   
  
DECLARE @PeriodYearBegin AS int, @PeriodYearEnd AS int, @PeriodYear AS int, @PeriodMonth AS int, @AMPeriod AS int, @LastPeriodOfLastYear AS int  
DECLARE @PeriodLastYearBegin AS int, @PeriodLastYearEnd AS int, @PeriodLastYear AS int, @LastYear AS int  
DECLARE @BranchCode AS char(3), @BranchName AS nvarchar(50), @DepartmentCode AS char(3), @TTL AS int  
DECLARE @AccountNumber AS varchar(10), @LastTTLAccNumber AS varchar(10)  
DECLARE @IntTempVar AS int, @SqlStr AS varchar(5000), @SqlStrCP AS varchar(200), @SqlStrBP AS varchar(200), @CalculationsForProfitAndLossStoredProc AS varchar(200)
DECLARE @GrossProfitTotalAccount AS varchar(10), @NetProfitTotalAccount AS varchar(10), @OverHeadTotalAccount AS varchar(10), @BSHStartAccount VARCHAR(10)
DECLARE @PLAppropriationAccount AS varchar(10), @Q AS char(1), @REAmount AS DECIMAL(28,4) 
DECLARE @AltAccountsListFromPeriodAnalysis AS varchar(max)
DECLARE @TransactionCategoryForQuery varchar(100) = ''

IF @TransactionCategory IS NOT NULL  
 SET @TransactionCategoryForQuery = @TransactionCategory  

SELECT * INTO #PRESENTATIONCATEGORIES FROM dbo.SplitStringToTable(@TransactionCategoryForQuery, DEFAULT)

--------------------------------------------------------------------------------------------  
-- Init Variables  
--------------------------------------------------------------------------------------------  
SET @Q = char(39)  
  
SELECT @GrossProfitTotalAccount = (SELECT AG_AccountNum FROM dbo.AccGlHeader  
 WHERE AG_PK = (SELECT CONVERT(uniqueidentifier, CONVERT(nvarchar(4000), CONVERT(varbinary(8000), SD_BinaryValue)))  
 FROM dbo.stmdata WHERE sd_name = 'GL_GROSS_PROFIT_TOTAL_ACCOUNT'))  
  
SELECT @NetProfitTotalAccount = (SELECT AG_AccountNum FROM dbo.AccGlHeader 
 WHERE AG_PK = (SELECT CONVERT(uniqueidentifier, CONVERT(nvarchar(4000), CONVERT(varbinary(8000), SD_BinaryValue)))  
 FROM dbo.stmdata WHERE sd_name = 'GL_NET_PROFIT_TOTAL_ACCOUNT'))  
  
SELECT @OverHeadTotalAccount = (SELECT AG_AccountNum FROM dbo.AccGlHeader
 WHERE AG_PK = (SELECT CONVERT(uniqueidentifier, CONVERT(nvarchar(4000), CONVERT(varbinary(8000), SD_BinaryValue)))  
 FROM dbo.stmdata WHERE sd_name = 'GL_OVERHEAD_TOTAL_ACCOUNT'))  
  
SELECT @PLAppropriationAccount = (SELECT AG_AccountNum FROM dbo.AccGlHeader
 WHERE AG_PK = (SELECT CONVERT(uniqueidentifier, CONVERT(nvarchar(4000), CONVERT(varbinary(8000), SD_BinaryValue)))  
 FROM dbo.stmdata WHERE sd_name = 'GL_PL_APPROPRIATION_ACCOUNT'))  

SELECT @BSHStartAccount = (SELECT AG_AccountNum FROM dbo.AccGlHeader
 WHERE AG_PK = (SELECT CONVERT(UNIQUEIDENTIFIER, CONVERT(NVARCHAR(4000), CONVERT(VARBINARY(8000), SD_BinaryValue)))
 FROM dbo.stmdata WHERE sd_name = 'GL_BS_ACCOUNT_START'))
  
SELECT @PeriodYear = CAST(LEFT(CAST(@Period AS char(6)), 4) AS int)
SELECT @PeriodMonth = CAST(RIGHT(CAST(@Period AS char(6)), 2) AS int)  
SELECT @PeriodLastYear = @Period - 100  
  
SELECT @LastYear = @PeriodYear - 1  
SELECT TOP 1 @PeriodYearBegin = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear ORDER BY AM_Period  
SELECT TOP 1 @PeriodYearEnd = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear ORDER BY AM_Period DESC  
SELECT TOP 1 @PeriodLastYearBegin = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @LastYear ORDER BY AM_Period  
SELECT TOP 1 @PeriodLastYearEnd = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @LastYear ORDER BY AM_Period DESC  
  
--------------------------------------------------------------------------------------------  
-- Create Temp Tables  
--------------------------------------------------------------------------------------------  
CREATE TABLE #PLPERIODS  
( 
 AccountPK UNIQUEIDENTIFIER, 
 AccountNumber varchar(10) COLLATE database_default,  
 AccountName nvarchar(50) COLLATE database_default,  
 AccountType char(3) COLLATE database_default,  
 Units varchar(3) COLLATE database_default,  
 PrintSequence int,  
 AccountNumberForSequence nvarchar(40) COLLATE database_default,  
 AdditionalDissection char(3) COLLATE database_default,
 HeaderDependsOnTotal UNIQUEIDENTIFIER
)  
  
CREATE TABLE #PLSINGLEPERIOD  
(  
 AccountPK uniqueidentifier,  
 AccountNumber nvarchar(40) COLLATE database_default,  
 AccountNumberForTotals nvarchar(40) COLLATE database_default,  
 AccountNumberForSequence nvarchar(40) COLLATE database_default,  
 PrintSequence int,  
 AccountName nvarchar(160) COLLATE database_default,  
 AccountType char(3) COLLATE database_default,  
 Units varchar(3) COLLATE database_default,
 HeaderDependsOnTotal UNIQUEIDENTIFIER,
 SectionType char(2) COLLATE database_default,  
 DebitCredit char(2) COLLATE database_default,  
 CurrentPeriodStandard DECIMAL(28,4),
 CurrentPeriodPresentationJournals DECIMAL(28,4),
 CurrentPeriod DECIMAL(28,4),
 YearToPeriodStandard DECIMAL(28,4),
 YearToPeriodPresentationJournals DECIMAL(28,4),
 YearToPeriod DECIMAL(28,4),
 PeriodLastYearStandard DECIMAL(28,4),
 PeriodLastYearPresentationJournals DECIMAL(28,4),
 PeriodLastYear DECIMAL(28,4),
 LastYearToPeriodStandard DECIMAL(28,4),
 LastYearToPeriodPresentationJournals DECIMAL(28,4),
 LastYearToPeriod DECIMAL(28,4),
 TotalLastYearStandard DECIMAL(28,4),
 TotalLastYearPresentationJournals DECIMAL(28,4),
 TotalLastYear DECIMAL(28,4),
 BudgetCurrentPeriod DECIMAL(28,4),  
 BudgetYearToPeriod DECIMAL(28,4),  
 BudgetLastYearTotal DECIMAL(28,4),  
 TotalYearBudget DECIMAL(28,4), 
 TTL int,  
 PercentageAccount varchar(10) COLLATE database_default,  
 ConsolidateAccount varchar(10) COLLATE database_default,  
 AlternateAccount varchar(10) COLLATE database_default,  
 BranchPK uniqueidentifier,  
 BranchCode char(3) COLLATE database_default,  
 BranchName nvarchar(50) COLLATE database_default,  
 DepartmentPK uniqueidentifier,  
 DepartmentCode char(3) COLLATE database_default,  
 DepartmentName varchar(35) COLLATE database_default,  
 PercentageAccountPK uniqueidentifier,  
 ConsolidateAccountPK uniqueidentifier,  
 AlternateAccountPK uniqueidentifier,  
 CurrentDebit DECIMAL(28,4),
 TotalCurrentDebitExcludeNTE DECIMAL(28,4),
 CurrentCredit DECIMAL(28,4),
 TotalCurrentCreditExcludeNTE DECIMAL(28,4),
 CurrentStandard DECIMAL(28,4),
 TotalCurrentStandExcludeNTE DECIMAL(28,4),
 CurrentPresentationJournals DECIMAL(28,4),
 TotalCurrentPresentationJournalsExcludeNTE DECIMAL(28,4),
 ClosingDebit DECIMAL(28,4),
 TotalClosingDebitExcludeNTE DECIMAL(28,4),
 ClosingCredit DECIMAL(28,4),
 TotalClosingCreditExcludeNTE DECIMAL(28,4),
 ClosingStandard DECIMAL(28,4),
 TotalClosingStandardExcludeNTE DECIMAL(28,4),
 ClosingPresentationJournals DECIMAL(28,4),
 TotalClosingPresentationJournalsExcludeNTE DECIMAL(28,4),
 CurrentYearMovement DECIMAL(28,4),
 GLAccountNum varchar(10) COLLATE database_default,  
 AccountNumGroupHeader varchar(10) COLLATE database_default,  
 CanRollUp char(1) COLLATE database_default,  
 BranchMgtCode VARCHAR(3) COLLATE database_default,
 IsGroupedByMgtCode INT DEFAULT(0),
)  
  
--------------------------------------------------------------------------------------------  
-- Add P0 Column (Opening Balance) to #PLPERIODSUPDATE for Trial Balance  
--------------------------------------------------------------------------------------------  
  
IF @ReportType = 'TBS'  
BEGIN  
 ALTER TABLE #PLPERIODS ADD P0 DECIMAL(28,4), P0ForCalculateTotal DECIMAL(28,4)
END  
  
--------------------------------------------------------------------------------------------  
-- Add Columns to #PLPERIODS  
--------------------------------------------------------------------------------------------  
SELECT @IntTempVar = 1  
DECLARE Cursor1 CURSOR FOR SELECT AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear AND AM_GC_COMPANY = @CompanyPK ORDER BY AM_Period   
OPEN Cursor1  
FETCH NEXT FROM Cursor1 INTO @AMPeriod  
WHILE (@@FETCH_STATUS <> -1)  
BEGIN  
 IF @IncludeBudget = 'Y'  
 BEGIN  
  SELECT @SqlStr = 'ALTER TABLE #PLPERIODS ADD P' + CAST(@IntTempVar AS char(2)) + ' DECIMAL(28,4), P' + RTRIM(CAST(@IntTempVar AS char(2))) + 'ForCalculateTotal DECIMAL(28,4), B' + CAST(@IntTempVar AS char(2)) + ' DECIMAL(28,4), B' + RTRIM(CAST(@IntTempVar AS char(2))) + 'ForCalculateTotal DECIMAL(28,4)' 
 END  
 ELSE  
 BEGIN  
  SELECT @SqlStr = 'ALTER TABLE #PLPERIODS ADD P' + CAST(@IntTempVar AS char(2)) + ' DECIMAL(28,4), P' + RTRIM(CAST(@IntTempVar AS char(2))) + 'ForCalculateTotal DECIMAL(28,4)' 
 END  
  
 EXEC (@SqlStr)  
   
 SELECT @IntTempVar = @IntTempVar + 1  
 FETCH NEXT FROM Cursor1 INTO @AMPeriod  
END  
CLOSE Cursor1  
DEALLOCATE Cursor1

--------------------------------------------------------------------------------------------  
-- Add a ClosingBalance to #PLPERIODS  
--------------------------------------------------------------------------------------------  
ALTER TABLE #PLPERIODS 
ADD CLOSINGBALANCE DECIMAL(28,4)
  
--------------------------------------------------------------------------------------------  
-- SET variables  
--------------------------------------------------------------------------------------------  
IF @ReportType = 'PNL'  
BEGIN  
	IF @IncludeBudget = 'Y'
	BEGIN
		INSERT INTO #PLPERIODS (AccountPK, AccountNumber, AccountName, AccountType, Units, PrintSequence, HeaderDependsOnTotal)
			SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_PrintSequence, AG_AG_HeaderDependsOnTotal
			FROM dbo.AccGLHeader
			WHERE AG_Column IN ('TS', 'OV', 'AP') AND AG_AccountType NOT IN ('BSH', 'ALT')
			ORDER BY AG_AccountNum
	END
	SET @SqlStrCP = '#PLSINGLEPERIOD.CurrentPeriod'  
	SET @SqlStrBP = ' = #PLSINGLEPERIOD.BudgetCurrentPeriod '  
	SET @CalculationsForProfitAndLossStoredProc = ':CurrentPeriod:';
END  
ELSE IF @ReportType = 'BSH'  
BEGIN  
 SET @SqlStrCP = '#PLSINGLEPERIOD.YearToPeriod'  
 SET @SqlStrBP = ' = #PLSINGLEPERIOD.BudgetYearToPeriod '  
 SET @CalculationsForProfitAndLossStoredProc = ':YearToPeriod:';
END  
ELSE IF @ReportType = 'TBS'  
BEGIN  
	INSERT INTO #PLPERIODS (AccountPK, AccountNumber, AccountName, AccountType, Units, PrintSequence, HeaderDependsOnTotal)
		SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_PrintSequence, AG_AG_HeaderDependsOnTotal
		FROM dbo.AccGLHeader
		WHERE AG_AccountType NOT IN ('TTL', 'CLN', 'HDR')
		ORDER BY AG_AccountNum

 SET @SqlStrCP = '#PLSINGLEPERIOD.CurrentPeriod * -1'  
 SET @SqlStrBP = ' = #PLSINGLEPERIOD.BudgetYearToPeriod * -1 '  
 SET @CalculationsForProfitAndLossStoredProc = ':CurrentPeriod:YearToPeriod:';
END  

---------------------------------------------------------------------------------------------------
-- Create list of ALT accounts for ProfitAndLossReport stored procedure to use in previous periods
---------------------------------------------------------------------------------------------------
IF @Period IS NOT NULL
BEGIN
SET @AltAccountsListFromPeriodAnalysis = ''
IF @IncludeBudget = 'Y'  
  BEGIN
	INSERT INTO #PLSINGLEPERIOD EXEC dbo.sp_Trancy_ID_ProfitAndLossReport @Period, @CompanyPK, @DepartmentList, @BranchList, 'Y', '', 'Y', @ReportType, '', '', '', '', '', '', @TransactionCategory, @BranchManagementCode, 'Y', NULL, @CalculationsForProfitAndLossStoredProc
	SELECT @SqlStr = 'UPDATE #PLPERIODS SET' + 
				     ' P' + CAST(@PeriodMonth AS char(2)) + ' = ' + @SqlStrCP + 
				     ', B' + CAST(@PeriodMonth AS char(2)) + @SqlStrBP  + 
				     ' FROM #PLSINGLEPERIOD INNER JOIN #PLPERIODS ON #PLPERIODS.AccountNumber = #PLSINGLEPERIOD.AccountNumber'  
  END  
ELSE  
  BEGIN
    INSERT INTO #PLSINGLEPERIOD EXEC dbo.sp_Trancy_ID_ProfitAndLossReport @Period, @CompanyPK, @DepartmentList, @BranchList, 'Y', '', '', @ReportType, '', '', '', '', @AdditionalDissection, '', @TransactionCategory, @BranchManagementCode, 'N', NULL, @CalculationsForProfitAndLossStoredProc
    INSERT INTO #PLPERIODS (AccountPK, AccountNumber, AccountName, AccountType, Units, PrintSequence, AdditionalDissection, HeaderDependsOnTotal)  
    (SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_PrintSequence,
	        CASE  
			  WHEN @AdditionalDissection = '' THEN ''  
			  WHEN @AdditionalDissection = 'Branch' THEN ISNULL(BranchCode, '')  
			  WHEN @AdditionalDissection = 'Department' THEN ISNULL(DepartmentCode, '') 
			END AS AdditionalDissection,
		    AG_AG_HeaderDependsOnTotal  
	 FROM dbo.AccGLHeader
	 INNER JOIN #PLSINGLEPERIOD ON AG_AccountNum = AccountNumber  
	
     UNION  
  
     SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_PrintSequence, '', AG_AG_HeaderDependsOnTotal
	 FROM dbo.AccGLHeader
     INNER JOIN #PLSINGLEPERIOD ON AG_AccountNum = AccountNumber AND (@AdditionalDissection = 'Branch' AND BranchCode IS NOT NULL OR @AdditionalDissection = 'Department' AND DepartmentCode IS NOT NULL)  
    )  
	
    EXCEPT  
	
    SELECT AccountPK, AccountNumber, AccountName, AccountType, Units, PrintSequence, AdditionalDissection, HeaderDependsOnTotal FROM #PLPERIODS
      	
    SELECT @SqlStr = 'UPDATE #PLPERIODS SET P' + CAST(@PeriodMonth AS char(2)) + ' = Amount, CLOSINGBALANCE = ISNULL(CLOSINGBALANCE, 0.00) + ISNULL(Amount, 0.00)   
					  FROM   
					  (SELECT ' + @SqlStrCP + ' AS Amount, #PLSINGLEPERIOD.AccountNumber ' + CASE WHEN @AdditionalDissection = '' THEN '' ELSE ', ' + 
					   @AdditionalDissection + 'Code AS AdditionalDissection' END + ' FROM #PLSINGLEPERIOD ' + CASE WHEN @AdditionalDissection = '' THEN '' ELSE '   
					   UNION   					  	  
					   SELECT SUM(CAST(' + @SqlStrCP + ' AS DECIMAL(28,4))) AS Amount, #PLSINGLEPERIOD.AccountNumber, '''' AS AdditionalDissection  
					   FROM #PLSINGLEPERIOD  
					   GROUP BY #PLSINGLEPERIOD.AccountNumber' END + '  
					   ) InnerSelect INNER JOIN #PLPERIODS ON #PLPERIODS.AccountNumber = InnerSelect.AccountNumber' + CASE WHEN @AdditionalDissection = '' THEN '' ELSE ' AND #PLPERIODS.AdditionalDissection = InnerSelect.AdditionalDissection' END  
  END  
EXEC (@SqlStr)
IF @ReportType = 'BSH'
BEGIN
  SELECT @AltAccountsListFromPeriodAnalysis = @AltAccountsListFromPeriodAnalysis + AccountNumber + ',' FROM #PLPERIODS WHERE AccountType = 'ALT' AND CLOSINGBALANCE <> 0.00  
END
IF @ReportType = 'TBS'
BEGIN
  SELECT @AltAccountsListFromPeriodAnalysis = @AltAccountsListFromPeriodAnalysis + AccountNumber + ',' FROM #PLSINGLEPERIOD WHERE (AccountType = 'ALT' AND DebitCredit = 'CR' AND YearToPeriod IS NOT NULL AND ClosingCredit IS NOT NULL)
																														    OR    (AccountType = 'ALT' AND DebitCredit = 'DR' AND YearToPeriod IS NOT NULL AND ClosingDebit IS NOT NULL)  
END
IF LEN(@AltAccountsListFromPeriodAnalysis) > 0
  SET @AltAccountsListFromPeriodAnalysis = SUBSTRING(@AltAccountsListFromPeriodAnalysis, 1, LEN(@AltAccountsListFromPeriodAnalysis) - 1)
END

--------------------------------------------------------------------------------------------  
-- GET Previous Year Opening (Trial Balance ONLY)  
--------------------------------------------------------------------------------------------  
IF @ReportType = 'TBS'  
BEGIN  
 DELETE FROM #PLSINGLEPERIOD 
 SET @LastPeriodOfLastYear = (SELECT TOP 1 AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear - 1 AND AM_GC_COMPANY = @CompanyPK ORDER BY AM_Period DESC)  
   
 INSERT INTO #PLSINGLEPERIOD EXEC dbo.sp_Trancy_ID_ProfitAndLossReport @LastPeriodOfLastYear, @CompanyPK, @DepartmentList, @BranchList, 'Y', '', '', 'TBS', '', '', '', '', '', '', @TransactionCategory, @BranchManagementCode, 'Y', @AltAccountsListFromPeriodAnalysis, ':YearToPeriod:' 
   
 UPDATE #PLPERIODS  
  SET P0 = 
	CASE
		WHEN #PLPERIODS.AccountType = 'NTE' AND #PLPERIODS.AccountNumber < @BSHStartAccount THEN NULL 
	ELSE
		 #PLSINGLEPERIOD.YearToPeriod * -1  
	END
  FROM #PLSINGLEPERIOD  
  INNER JOIN #PLPERIODS  
   ON #PLPERIODS.AccountNumber = #PLSINGLEPERIOD.AccountNumber  
  WHERE #PLPERIODS.AccountType <> 'P&L'  
 
 --UPDATE Retained Earnings Account  
 SELECT @REAmount = SUM(CAST(agg.AA_Amount AS DECIMAL(28,4)))
  FROM dbo.AccGLAggregate agg 
  INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK  
  INNER JOIN dbo.GlbBranch ON agg.AA_GB = GlbBranch.GB_PK  
  WHERE GlbBranch.GB_GC = @CompanyPK  
  AND agg.AA_Period <= @LastPeriodOfLastYear  
  AND AG_AccountNum = @PLAppropriationAccount  
  AND (agg.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR agg.AA_TransactionCategory = '')  
  
 UPDATE #PLPERIODS  
 SET P0 = @REAmount  
 WHERE #PLPERIODS.AccountNumber = @PLAppropriationAccount  
  
 SELECT @REAmount = SUM(CAST(agg.AA_Amount AS DECIMAL(28,4)))
  FROM dbo.AccGLAggregate agg  
  INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK  
  INNER JOIN dbo.GlbBranch ON agg.AA_GB = GlbBranch.GB_PK  
  WHERE GlbBranch.GB_GC = @CompanyPK  
  AND AG_AccountType = 'P&L'  
  AND agg.AA_Period <= @LastPeriodOfLastYear  
  AND (agg.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR agg.AA_TransactionCategory = '')  

 UPDATE #PLPERIODS  
 SET P0 = CASE WHEN ISNULL(P0, 0) + ISNULL(@REAmount, 0) = 0 THEN NULL ELSE ISNULL(P0, 0) + ISNULL(@REAmount, 0) END  
 WHERE #PLPERIODS.AccountNumber = @PLAppropriationAccount
    
END

--------------------------------------------------------------------------------------------  
-- UPDATE Periods  
--------------------------------------------------------------------------------------------  
SELECT @IntTempVar = @PeriodMonth - 1;

IF @PeriodMonth > 1 -- Only need to add more periods if @PeriodMonth > 1, we have already added 1 period in previous section
BEGIN
DECLARE Cursor2 CURSOR FOR SELECT AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear AND AM_Period < @Period AND AM_GC_COMPANY = @CompanyPK ORDER BY AM_Period DESC
OPEN Cursor2  
FETCH NEXT FROM Cursor2 INTO @AMPeriod  
WHILE (@@FETCH_STATUS <> -1)  
BEGIN  
 DELETE FROM #PLSINGLEPERIOD  
 IF @IncludeBudget = 'Y'  
 BEGIN
  INSERT INTO #PLSINGLEPERIOD EXEC dbo.sp_Trancy_ID_ProfitAndLossReport @AMPeriod, @CompanyPK, @DepartmentList, @BranchList, 'Y', '', 'Y', @ReportType, '', '', '', '', '', '', @TransactionCategory, @BranchManagementCode, 'Y', @AltAccountsListFromPeriodAnalysis, @CalculationsForProfitAndLossStoredProc
  
  SELECT @SqlStr = 'UPDATE #PLPERIODS SET'  
   + ' P' + CAST(@IntTempVar AS char(2)) + ' = ' + @SqlStrCP  
   + ', B' + CAST(@IntTempVar AS char(2)) + @SqlStrBP  
   + ' FROM #PLSINGLEPERIOD INNER JOIN #PLPERIODS ON #PLPERIODS.AccountNumber = #PLSINGLEPERIOD.AccountNumber'  
 END  
 ELSE  
 BEGIN
  INSERT INTO #PLSINGLEPERIOD EXEC dbo.sp_Trancy_ID_ProfitAndLossReport @AMPeriod, @CompanyPK, @DepartmentList, @BranchList, 'Y', '', '', @ReportType, '', '', '', '', @AdditionalDissection, '', @TransactionCategory, @BranchManagementCode, 'N', @AltAccountsListFromPeriodAnalysis, @CalculationsForProfitAndLossStoredProc
  INSERT INTO #PLPERIODS (AccountPK, AccountNumber, AccountName, AccountType, Units, PrintSequence, AdditionalDissection, HeaderDependsOnTotal)  
  (SELECT   
   AG_PK,
   AG_AccountNum,   
   AG_Description,   
   AG_AccountType,   
   AG_StatisticalUnits,  
   AG_PrintSequence,  
   CASE  
	WHEN @AdditionalDissection = '' THEN ''  
	WHEN @AdditionalDissection = 'Branch' THEN ISNULL(BranchCode, '')  
	WHEN @AdditionalDissection = 'Department' THEN ISNULL(DepartmentCode, '') 
   END AS AdditionalDissection,
   AG_AG_HeaderDependsOnTotal  
  FROM   
   dbo.AccGLHeader
   INNER JOIN #PLSINGLEPERIOD ON AG_AccountNum = AccountNumber  
	
  UNION  
  
  SELECT
   AG_PK,
   AG_AccountNum,   
   AG_Description,   
   AG_AccountType,   
   AG_StatisticalUnits,  
   AG_PrintSequence,  
   '',
   AG_AG_HeaderDependsOnTotal
  FROM   
   dbo.AccGLHeader
   INNER JOIN #PLSINGLEPERIOD   
   ON   
	AG_AccountNum = AccountNumber  
	AND   
	(  
	 @AdditionalDissection = 'Branch' AND BranchCode IS NOT NULL  
	 OR @AdditionalDissection = 'Department' AND DepartmentCode IS NOT NULL  
	)  
  )  
	
  EXCEPT  
	
  SELECT  
   AccountPK, AccountNumber, AccountName, AccountType, Units, PrintSequence, AdditionalDissection, HeaderDependsOnTotal
  FROM   
   #PLPERIODS
      	
  SELECT @SqlStr =   
  'UPDATE #PLPERIODS   
   SET P' + CAST(@IntTempVar AS char(2)) + ' = Amount   
  FROM   
   (  
	SELECT  
	 ' + @SqlStrCP + ' AS Amount,   
	 #PLSINGLEPERIOD.AccountNumber   
	 ' + CASE WHEN @AdditionalDissection = '' THEN '' ELSE ', ' + @AdditionalDissection + 'Code AS AdditionalDissection' END + '  
	FROM #PLSINGLEPERIOD  
	 
	' + CASE WHEN @AdditionalDissection = '' THEN '' ELSE '   
	UNION   
	  
	SELECT  
	 SUM(CAST(' + @SqlStrCP + ' AS DECIMAL(28,4))) AS Amount,   
	 #PLSINGLEPERIOD.AccountNumber,  
	 '''' AS AdditionalDissection  
	FROM #PLSINGLEPERIOD  
	GROUP BY #PLSINGLEPERIOD.AccountNumber' END + '  
   ) InnerSelect   
   INNER JOIN #PLPERIODS ON #PLPERIODS.AccountNumber = InnerSelect.AccountNumber' + CASE WHEN @AdditionalDissection = '' THEN '' ELSE ' AND #PLPERIODS.AdditionalDissection = InnerSelect.AdditionalDissection' END  
   
 END  
 
 EXEC (@SqlStr)  
    
 SELECT @IntTempVar = @IntTempVar - 1  
 FETCH NEXT FROM Cursor2 INTO @AMPeriod  
END  
CLOSE Cursor2  
DEALLOCATE Cursor2
END  

--------------------------------------------------------------------------------------------  
-- REMOVE garbage  
--------------------------------------------------------------------------------------------  
  
DELETE FROM #PLPERIODS   
FROM #PLPERIODS   
INNER JOIN dbo.AccGLHeader ON AccountNumber = AG_AccountNum  
WHERE   
 @ReportType = 'PNL' AND (NOT AG_Column IN ('TS', 'OV', 'AP') OR AG_AccountType IN ('BSH', 'ALT'))  
 OR @ReportType = 'BSH' AND NOT AG_Column IN ('OE', 'AS', 'LI')  
 OR @ReportType = 'TBS' AND AG_AccountType IN ('TTL', 'CLN', 'HDR')

--------------------------------------------------------------------------------------------  
-- REMOVE Zero value Accounts  
--------------------------------------------------------------------------------------------  
  
IF @SummaryType = 'TTLONLY'  
BEGIN  
 DELETE FROM #PLPERIODS WHERE AccountType <> 'TTL'  
END  
ELSE IF @SummaryType = 'NETONLY'  
BEGIN  
 DELETE FROM #PLPERIODS WHERE AccountNumber NOT IN (ISNULL(@GrossProfitTotalAccount,''), ISNULL(@NetProfitTotalAccount,''), ISNULL(@OverHeadTotalAccount,''))  
END  
ELSE IF @InclZeroBal <> 'Y'  
BEGIN  
 SELECT @SqlStr = ''  
 IF @ReportType = 'TBS'  
 BEGIN  
  IF @IncludeBudget = 'Y'  
  BEGIN  
   SELECT @SqlStr = @SqlStr + ' AND (B0 IS NULL OR B0 = 0)'  
  END  
  ELSE  
  BEGIN  
   SELECT @SqlStr = @SqlStr + ' AND (P0 IS NULL OR P0 = 0)'  
  END  
 END  
	
 SELECT @IntTempVar = 1  
 DECLARE Cursor3 CURSOR FOR SELECT AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear AND AM_Period <= @Period AND AM_GC_COMPANY = @CompanyPK  
 OPEN Cursor3  
 FETCH NEXT FROM Cursor3 INTO @AMPeriod  
 WHILE (@@FETCH_STATUS <> -1)  
 BEGIN  
  IF @IncludeBudget = 'Y'  
  BEGIN  
   SELECT @SqlStr = @SqlStr + ' AND (B' + CAST(@IntTempVar AS char(2)) + ' IS NULL OR B' + CAST(@IntTempVar AS char(2)) + ' = 0)'  
  END  
  ELSE  
  BEGIN  
   SELECT @SqlStr = @SqlStr + ' AND (P' + CAST(@IntTempVar AS char(2)) + ' IS NULL OR P' + CAST(@IntTempVar AS char(2)) + ' = 0)'  
  END  
   
  SELECT @IntTempVar = @IntTempVar + 1  
  FETCH NEXT FROM Cursor3 INTO @AMPeriod  
 END  
 CLOSE Cursor3  
 DEALLOCATE Cursor3  
  
 SELECT @SqlStr = 'DELETE FROM #PLPERIODS WHERE AccountType IN (' + @Q + 'ALT' + @Q + ',' + @Q + 'P&L' + @Q + ',' + @Q + 'NTE' + @Q + ',' + @Q + 'BSH' + @Q + ')' + @SqlStr  
 EXEC (@SqlStr)   
END  
  
--------------------------------------------------------------------------------------------
-- Group all Trancy Revenue / Cost detail accounts under their mapped CLN totals.
-- Mapping source: TLI_Direction_CLN_Mapping.xlsx (By CLN TRN).
-- Detail rows are displayed first; each corresponding total row follows its details.
-- This section changes display sequence only. It does not change account balances.
--------------------------------------------------------------------------------------------

DECLARE @RevenueCostGroupPrintSequence INT;

CREATE TABLE #RevenueCostAccountMapping
(
    DetailAccount VARCHAR(10) COLLATE database_default NOT NULL PRIMARY KEY,
    ConsolidateAccount VARCHAR(10) COLLATE database_default NOT NULL
);

INSERT INTO #RevenueCostAccountMapping (DetailAccount, ConsolidateAccount)
VALUES
    ('1626.10.20', '1631.00.00'),
    ('1626.10.10', '1631.00.00'),
    ('1625.10.20', '1631.00.00'),
    ('1625.10.10', '1631.00.00'),
    ('1624.10.20', '1631.00.00'),
    ('1624.10.10', '1631.00.00'),
    ('1623.10.20', '1631.00.00'),
    ('1623.10.10', '1631.00.00'),
    ('1622.10.20', '1631.00.00'),
    ('1622.10.10', '1631.00.00'),
    ('1618.10.20', '1631.00.00'),
    ('1618.10.10', '1631.00.00'),
    ('1617.10.20', '1631.00.00'),
    ('1617.10.10', '1631.00.00'),
    ('1616.10.20', '1631.00.00'),
    ('1616.10.10', '1631.00.00'),
    ('1630.20.20', '1632.00.00'),
    ('1630.20.10', '1632.00.00'),
    ('1629.20.20', '1632.00.00'),
    ('1629.20.10', '1632.00.00'),
    ('1628.20.20', '1632.00.00'),
    ('1628.20.10', '1632.00.00'),
    ('1627.20.20', '1632.00.00'),
    ('1627.20.10', '1632.00.00'),
    ('1626.20.20', '1632.00.00'),
    ('1626.20.10', '1632.00.00'),
    ('1625.20.20', '1632.00.00'),
    ('1625.20.10', '1632.00.00'),
    ('1624.20.20', '1632.00.00'),
    ('1624.20.10', '1632.00.00'),
    ('1623.20.20', '1632.00.00'),
    ('1623.20.10', '1632.00.00'),
    ('1622.20.20', '1632.00.00'),
    ('1622.20.10', '1632.00.00'),
    ('1621.20.20', '1632.00.00'),
    ('1621.20.10', '1632.00.00'),
    ('1620.20.20', '1632.00.00'),
    ('1620.20.10', '1632.00.00'),
    ('1619.20.20', '1632.00.00'),
    ('1619.20.10', '1632.00.00'),
    ('1618.20.20', '1632.00.00'),
    ('1618.20.10', '1632.00.00'),
    ('1617.20.20', '1632.00.00'),
    ('1617.20.10', '1632.00.00'),
    ('1616.20.20', '1632.00.00'),
    ('1616.20.10', '1632.00.00'),
    ('1644.10.20', '1648.00.00'),
    ('1644.10.10', '1648.00.00'),
    ('1643.10.20', '1648.00.00'),
    ('1643.10.10', '1648.00.00'),
    ('1642.10.20', '1648.00.00'),
    ('1642.10.10', '1648.00.00'),
    ('1641.10.20', '1648.00.00'),
    ('1641.10.10', '1648.00.00'),
    ('1640.10.20', '1648.00.00'),
    ('1640.10.10', '1648.00.00'),
    ('1639.10.20', '1648.00.00'),
    ('1639.10.10', '1648.00.00'),
    ('1636.10.20', '1648.00.00'),
    ('1636.10.10', '1648.00.00'),
    ('1635.10.20', '1648.00.00'),
    ('1635.10.10', '1648.00.00'),
    ('1634.10.20', '1648.00.00'),
    ('1634.10.10', '1648.00.00'),
    ('1633.10.20', '1648.00.00'),
    ('1633.10.10', '1648.00.00'),
    ('1648.20.20', '1649.00.00'),
    ('1648.20.10', '1649.00.00'),
    ('1647.20.20', '1649.00.00'),
    ('1647.20.10', '1649.00.00'),
    ('1646.20.20', '1649.00.00'),
    ('1646.20.10', '1649.00.00'),
    ('1645.20.20', '1649.00.00'),
    ('1645.20.10', '1649.00.00'),
    ('1644.20.20', '1649.00.00'),
    ('1644.20.10', '1649.00.00'),
    ('1643.20.20', '1649.00.00'),
    ('1643.20.10', '1649.00.00'),
    ('1642.20.20', '1649.00.00'),
    ('1642.20.10', '1649.00.00'),
    ('1641.20.20', '1649.00.00'),
    ('1641.20.10', '1649.00.00'),
    ('1640.20.20', '1649.00.00'),
    ('1640.20.10', '1649.00.00'),
    ('1639.20.20', '1649.00.00'),
    ('1639.20.10', '1649.00.00'),
    ('1638.20.20', '1649.00.00'),
    ('1638.20.10', '1649.00.00'),
    ('1637.20.20', '1649.00.00'),
    ('1637.20.10', '1649.00.00'),
    ('1636.20.20', '1649.00.00'),
    ('1636.20.10', '1649.00.00'),
    ('1635.20.20', '1649.00.00'),
    ('1635.20.10', '1649.00.00'),
    ('1634.20.20', '1649.00.00'),
    ('1634.20.10', '1649.00.00'),
    ('1633.20.20', '1649.00.00'),
    ('1633.20.10', '1649.00.00'),
    ('1660.10.20', '1664.00.00'),
    ('1660.10.10', '1664.00.00'),
    ('1659.10.20', '1664.00.00'),
    ('1659.10.10', '1664.00.00'),
    ('1658.10.20', '1664.00.00'),
    ('1658.10.10', '1664.00.00'),
    ('1657.10.20', '1664.00.00'),
    ('1657.10.10', '1664.00.00'),
    ('1656.10.20', '1664.00.00'),
    ('1656.10.10', '1664.00.00'),
    ('1655.10.20', '1664.00.00'),
    ('1655.10.10', '1664.00.00'),
    ('1654.10.20', '1664.00.00'),
    ('1654.10.10', '1664.00.00'),
    ('1653.10.20', '1664.00.00'),
    ('1653.10.10', '1664.00.00'),
    ('1652.10.20', '1664.00.00'),
    ('1652.10.10', '1664.00.00'),
    ('1651.10.20', '1664.00.00'),
    ('1651.10.10', '1664.00.00'),
    ('1650.10.20', '1664.00.00'),
    ('1650.10.10', '1664.00.00'),
    ('1663.20.20', '1665.00.00'),
    ('1663.20.10', '1665.00.00'),
    ('1662.20.20', '1665.00.00'),
    ('1662.20.10', '1665.00.00'),
    ('1661.20.20', '1665.00.00'),
    ('1661.20.10', '1665.00.00'),
    ('1660.20.20', '1665.00.00'),
    ('1660.20.10', '1665.00.00'),
    ('1659.20.20', '1665.00.00'),
    ('1659.20.10', '1665.00.00'),
    ('1658.20.20', '1665.00.00'),
    ('1658.20.10', '1665.00.00'),
    ('1657.20.20', '1665.00.00'),
    ('1657.20.10', '1665.00.00'),
    ('1656.20.20', '1665.00.00'),
    ('1656.20.10', '1665.00.00'),
    ('1655.20.20', '1665.00.00'),
    ('1655.20.10', '1665.00.00'),
    ('1654.20.20', '1665.00.00'),
    ('1654.20.10', '1665.00.00'),
    ('1653.20.20', '1665.00.00'),
    ('1653.20.10', '1665.00.00'),
    ('1652.20.20', '1665.00.00'),
    ('1652.20.10', '1665.00.00'),
    ('1651.20.20', '1665.00.00'),
    ('1651.20.10', '1665.00.00'),
    ('1650.20.20', '1665.00.00'),
    ('1650.20.10', '1665.00.00'),
    ('1666.20.10', '1665.00.00'),
    ('1667.20.10', '1665.00.00');

-- Use one common sequence block for all six groups, while retaining the
-- requested group order: Revenue EXP, Cost EXP, Revenue IMP, Cost IMP,
-- Revenue LOCAL, Cost LOCAL.
SELECT @RevenueCostGroupPrintSequence = MIN(PrintSequence)
FROM #PLPERIODS
WHERE AccountNumber IN ('1631.00.00', '1632.00.00', '1648.00.00', '1649.00.00', '1664.00.00', '1665.00.00')
   OR AccountNumber IN (SELECT DetailAccount FROM #RevenueCostAccountMapping)
   OR AccountNumber IN
   (
		'1010.10.10',
			'1010.10.20',
			'1020.10.10',
			'1020.10.20',
			'1030.10.10',
			'1030.10.20',
			'1040.10.10',
			'1040.10.20',
			'1050.10.10',
			'1050.10.20',
			'1060.10.10',
			'1060.10.20',
			'1070.10.10',
			'1070.10.20',
			'1080.10.10',
			'1080.10.20',
			'1090.10.10',
			'1090.10.20',
			'1110.10.10',
			'1110.10.20',
			'1010.20.10',
			'1010.20.20',
			'1030.20.10',
			'1030.20.20',
			'1040.20.10',
			'1040.20.20',
			'1050.20.10',
			'1050.20.20',
			'1060.20.10',
			'1060.20.20',
			'1070.20.10',
			'1070.20.20',
			'1080.20.10',
			'1080.20.20',
			'1090.20.10',
			'1090.20.20',
			'1110.20.10',
			'1110.20.20',
			'1320.20.00'
   );

-- Reset all rows to their normal sequence before applying the custom groups.
UPDATE #PLPERIODS
SET AccountNumberForSequence =
    REPLICATE('0', 3 - LEN(PrintSequence))
    + CAST(PrintSequence AS NVARCHAR(3))
    + AccountNumber;

-- Place PROFIT AND LOSS ACCOUNT above the 39 custom Revenue / Cost accounts.
UPDATE PLTop
SET AccountNumberForSequence =
    REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
    + CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
    + '00000' + PLTop.AccountNumber
FROM #PLPERIODS AS PLTop
WHERE UPPER(LTRIM(RTRIM(PLTop.AccountName))) = 'PROFIT AND LOSS ACCOUNT';

-- Additional Revenue / Cost accounts: displayed before Revenue EXP.
UPDATE TopPL
SET AccountNumberForSequence =
    REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
    + CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
    + '00'
    + RIGHT('000' + CAST(TopAccounts.DisplaySequence AS VARCHAR(3)), 3)
    + TopPL.AccountNumber
FROM #PLPERIODS AS TopPL
INNER JOIN
(
    VALUES
			('1010.10.10', 1),
			('1010.10.20', 2),
			('1020.10.10', 3),
			('1020.10.20', 4),
			('1030.10.10', 5),
			('1030.10.20', 6),
			('1040.10.10', 7),
			('1040.10.20', 8),
			('1050.10.10', 9),
			('1050.10.20', 10),
			('1060.10.10', 11),
			('1060.10.20', 12),
			('1070.10.10', 13),
			('1070.10.20', 14),
			('1080.10.10', 15),
			('1080.10.20', 16),
			('1090.10.10', 17),
			('1090.10.20', 18),
			('1110.10.10', 19),
			('1110.10.20', 20),
			('1010.20.10', 21),
			('1010.20.20', 22),
			('1030.20.10', 23),
			('1030.20.20', 24),
			('1040.20.10', 25),
			('1040.20.20', 26),
			('1050.20.10', 27),
			('1050.20.20', 28),
			('1060.20.10', 29),
			('1060.20.20', 30),
			('1070.20.10', 31),
			('1070.20.20', 32),
			('1080.20.10', 33),
			('1080.20.20', 34),
			('1090.20.10', 35),
			('1090.20.20', 36),
			('1110.20.10', 37),
			('1110.20.20', 38),
			('1320.20.00', 39)
) AS TopAccounts(AccountNumber, DisplaySequence)
    ON TopAccounts.AccountNumber = TopPL.AccountNumber;

-- Detail rows: common sequence + group rank + detail rank + account number.
UPDATE DetailPL
SET AccountNumberForSequence =
    REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
    + CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
    + CASE Mapping.ConsolidateAccount
        WHEN '1631.00.00' THEN '01'
        WHEN '1632.00.00' THEN '02'
        WHEN '1648.00.00' THEN '03'
        WHEN '1649.00.00' THEN '04'
        WHEN '1664.00.00' THEN '05'
        WHEN '1665.00.00' THEN '06'
      END
    + '0'
    + DetailPL.AccountNumber
FROM #PLPERIODS AS DetailPL
INNER JOIN #RevenueCostAccountMapping AS Mapping
    ON Mapping.DetailAccount = DetailPL.AccountNumber;

-- Total rows: same sequence + same group rank + total rank.
-- Match by account number only because Period Analysis may represent these
-- summary rows with a different AccountType from the main P&L report.
UPDATE TotalPL
SET AccountNumberForSequence =
    REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
    + CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
    + CASE TotalPL.AccountNumber
        WHEN '1631.00.00' THEN '01'
        WHEN '1632.00.00' THEN '02'
        WHEN '1648.00.00' THEN '03'
        WHEN '1649.00.00' THEN '04'
        WHEN '1664.00.00' THEN '05'
        WHEN '1665.00.00' THEN '06'
      END
    + '1'
    + TotalPL.AccountNumber
FROM #PLPERIODS AS TotalPL
WHERE TotalPL.AccountNumber IN ('1631.00.00', '1632.00.00', '1648.00.00', '1649.00.00', '1664.00.00', '1665.00.00');

DROP TABLE #RevenueCostAccountMapping;

IF @InclZeroBal <> 'Y' AND @ReportType = 'PNL'
BEGIN	
	SELECT @IntTempVar = 1  
	SELECT @SqlStr = ''

	DECLARE Cursor4 CURSOR FOR SELECT AM_Period FROM dbo.AccPeriodManagement   WHERE AM_Year = @PeriodYear AND AM_Period <= @Period AND AM_GC_COMPANY = @CompanyPK ORDER BY AM_Period   
	OPEN Cursor4  
	FETCH NEXT FROM Cursor4 INTO @AMPeriod  
	WHILE (@@FETCH_STATUS <> -1)  
	BEGIN
		SELECT @SqlStr = @SqlStr +  ' (t.P' + CAST(@IntTempVar AS char(2)) + ' IS NULL OR t.P' + CAST(@IntTempVar AS char(2)) + ' = 0) AND'
		SELECT @IntTempVar = @IntTempVar + 1  
		FETCH NEXT FROM Cursor4 INTO @AMPeriod
	END
	CLOSE Cursor4
	DEALLOCATE Cursor4
	 
	IF (LEN(@SqlStr) > 3)
	BEGIN
		SET @SqlStr = LEFT(@SqlStr, LEN(@SqlStr) - 3)
	  
		SET @SqlStr = 
		'DELETE FROM #PLPERIODS
			WHERE AccountType IN (''HDR'', ''TTL'')
			AND ( 
				AccountPK IN 
					(
					SELECT 	h.HeaderDependsOnTotal 
						FROM #PLPERIODS h
						INNER JOIN #PLPERIODS t on h.HeaderDependsOnTotal = t.AccountPK  
						WHERE' +  @SqlStr +							
					'UNION ALL
					SELECT 	h.AccountPK 
						FROM #PLPERIODS h
						INNER JOIN #PLPERIODS t on h.HeaderDependsOnTotal = t.AccountPK  
						WHERE ' + @SqlStr + 
					')
				)'			 
		 EXEC(@SqlStr)
	 END
END

ALTER TABLE #PLPERIODS DROP COLUMN AccountPK
ALTER TABLE #PLPERIODS DROP COLUMN HeaderDependsOnTotal
ALTER TABLE #PLPERIODS DROP COLUMN CLOSINGBALANCE

--------------------------------------------------------------------------------------------  
-- Update columns that use for calculte total amount
--------------------------------------------------------------------------------------------  
IF @ReportType = 'TBS'  
BEGIN  
	UPDATE #PLPERIODS SET P0ForCalculateTotal = 
		CASE 
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE P0
		END
END

SELECT @IntTempVar = 1  
DECLARE Cursor5 CURSOR FOR SELECT AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear AND AM_GC_COMPANY = @CompanyPK ORDER BY AM_Period   
OPEN Cursor5  
FETCH NEXT FROM Cursor5 INTO @AMPeriod 
WHILE (@@FETCH_STATUS <> -1)  
BEGIN  
 IF @IncludeBudget = 'Y'  
 BEGIN  
	SELECT @SqlStr = 'UPDATE #PLPERIODS SET P' + RTRIM(CAST(@IntTempVar AS char(2))) + 'ForCalculateTotal = 
			CASE 
				WHEN AccountType = ''NTE''
				THEN 0
				ELSE P' + CAST(@IntTempVar AS char(2)) + '
			END,
			B' + RTRIM(CAST(@IntTempVar AS char(2))) + 'ForCalculateTotal = 
			CASE 
				WHEN AccountType = ''NTE''
				THEN 0
				ELSE B' + CAST(@IntTempVar AS char(2)) + '
			END'
 END  
 ELSE  
 BEGIN  
	SELECT @SqlStr = 'UPDATE #PLPERIODS SET P' + RTRIM(CAST(@IntTempVar AS char(2))) + 'ForCalculateTotal = 
		CASE 
			WHEN AccountType = ''NTE''
			THEN 0
			ELSE P' + CAST(@IntTempVar AS char(2)) + '
		END'
 END  
  
 EXEC (@SqlStr)  
   
 SELECT @IntTempVar = @IntTempVar + 1  
 FETCH NEXT FROM Cursor5 INTO @AMPeriod 
END  
CLOSE Cursor5  
DEALLOCATE Cursor5

SELECT * FROM #PLPERIODS ORDER BY AccountNumberForSequence, CASE WHEN AdditionalDissection = '' THEN 2 ELSE 1 END
