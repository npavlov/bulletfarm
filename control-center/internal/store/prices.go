package store

// A USD rate per million tokens is also the rate in microdollars per token.
// The cast keeps fractional microdollars until the group total is rounded.
// Where a model has its own rate for one-hour cache writes, a response whose
// cache duration was not recorded (NULL) stays unpriced.
// Historical explicit amounts remain usable for models without a configured rate.
const pricedUsage = `WITH prices AS (
	SELECT value->>'model' model, CAST(value->>'input' AS REAL) input,
		CAST(value->>'output' AS REAL) output, CAST(value->>'cacheRead' AS REAL) cache_read,
		CAST(value->>'cacheWrite' AS REAL) cache_write, CAST(nullif(value->>'cacheWrite1h','') AS REAL) cache_write_1h FROM json_each(?)
), priced AS (
	SELECT u.*, u.input_tokens+u.output_tokens+u.cache_read_tokens+u.cache_write_tokens tokens,
		CASE WHEN p.model IS NOT NULL THEN
			p.input*u.input_tokens + p.output*u.output_tokens + p.cache_read*u.cache_read_tokens +
			CASE WHEN p.cache_write_1h IS NULL OR u.cache_write_tokens=0 THEN p.cache_write*u.cache_write_tokens
				ELSE p.cache_write*(u.cache_write_tokens-u.cache_write_1h_tokens) + p.cache_write_1h*u.cache_write_1h_tokens END
			WHEN u.cost_microusd>0 THEN u.cost_microusd END amount
	FROM token_usage u LEFT JOIN prices p ON p.model=u.model
)`

const completeCost = `CASE WHEN count(u.id)>0 AND count(u.amount)=count(u.id) THEN CAST(round(sum(u.amount)) AS INTEGER) END`
