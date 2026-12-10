package web

import "embed"

//go:embed index.html style.css privacy terms
var FS embed.FS
