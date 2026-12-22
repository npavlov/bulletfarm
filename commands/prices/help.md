Usage: bulletfarm prices [list | published | confirm MODEL... | set MODEL INPUT OUTPUT CACHE_READ CACHE_WRITE [CACHE_WRITE_1H]] [--json]

`published` shows the vendor's published prices of the models this city
configures or has used, with their source and date. It saves nothing: `confirm`
saves the ones you name. A model without a published price stays unpriced until
you `set` its rates.

Supply prices in USD per million tokens, with up to six decimal places.
Use zero for a free category. CACHE_WRITE_1H is the rate of one-hour cache
writes, for a vendor that charges them differently.
Changing a model's rates updates historical costs.
