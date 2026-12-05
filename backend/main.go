package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"todo-app-aws-ec2-backend/database"
	"todo-app-aws-ec2-backend/handlers"

	"github.com/gin-gonic/gin"
)

func main() {
	// Connect to the database
	database.ConnectDB()

	router := gin.Default()
	router.SetTrustedProxies(nil)
	registerRoutes(router)

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	// HTTP server with graceful shutdown
	srv := &http.Server{
		Addr:    ":" + port,
		Handler: router,
	}

	// Run the server in a goroutine
	go func() {
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("ERROR: Unable to start the server: %v", err)
		}
	}()

	log.Printf("Server started on port %s", port)

	// Wait for SIGTERM/SIGINT
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGTERM, syscall.SIGINT)
	<-quit
	log.Println("Shutting down server...")

	// Graceful shutdown with a 10-second timeout
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	if err := srv.Shutdown(ctx); err != nil {
		log.Fatal("Server forced to shutdown:", err)
	}

	// Close the database connection
	if sqlDB, err := database.DB.DB(); err == nil {
		sqlDB.Close()
		log.Println("Database connection closed")
	}

	log.Println("Server exited gracefully")
}

func registerRoutes(router *gin.Engine) {
	router.SetTrustedProxies(nil)

	// Simple CORS middleware for the React application
	router.Use(func(c *gin.Context) {
		c.Writer.Header().Set("Access-Control-Allow-Origin", "*")
		c.Writer.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		c.Writer.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
		if c.Request.Method == "OPTIONS" {
			c.AbortWithStatus(204)
			return
		}
		c.Next()
	})

	// Health check endpoint
	router.GET("/health", func(c *gin.Context) {
		sqlDB, err := database.DB.DB()
		if err != nil {
			c.JSON(503, gin.H{"status": "unhealthy", "error": "database connection failed"})
			return
		}
		if err := sqlDB.Ping(); err != nil {
			c.JSON(503, gin.H{"status": "unhealthy", "error": "database ping failed"})
			return
		}
		c.JSON(200, gin.H{"status": "healthy"})
	})

	// Define routes
	router.GET("/", func(c *gin.Context) {
		c.JSON(200, gin.H{
			"message": "Backend ToDo API is running!",
		})
	})

	registerTaskRoutes := func(group *gin.RouterGroup) {
		group.GET("/tasks", handlers.GetTasks)
		group.POST("/tasks", handlers.CreateTask)
		group.PUT("/tasks/:id", handlers.UpdateTask)
		group.DELETE("/tasks/:id", handlers.DeleteTask)
	}

	registerTaskRoutes(router.Group(""))
	registerTaskRoutes(router.Group("/api"))
}
