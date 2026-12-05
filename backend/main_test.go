package main

import (
	"testing"

	"github.com/gin-gonic/gin"
)

func TestRegisterRoutesIncludesDirectAndPrefixedTaskRoutes(t *testing.T) {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	registerRoutes(router)

	required := map[string]bool{
		"GET /tasks":            false,
		"POST /tasks":           false,
		"PUT /tasks/:id":        false,
		"DELETE /tasks/:id":     false,
		"GET /api/tasks":        false,
		"POST /api/tasks":       false,
		"PUT /api/tasks/:id":    false,
		"DELETE /api/tasks/:id": false,
	}

	for _, route := range router.Routes() {
		key := route.Method + " " + route.Path
		if _, ok := required[key]; ok {
			required[key] = true
		}
	}

	for route, found := range required {
		if !found {
			t.Errorf("missing route %s", route)
		}
	}
}
