-- gc-probe's export loads: a returned function that reads a global
return { mode = function() return tostring(_VERSION) end }
