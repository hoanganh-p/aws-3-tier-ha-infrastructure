package database

import (
	"fmt"
	"log"
	"os"
	"time"
	"todo-app-aws-ec2-backend/models"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

var DB *gorm.DB

// Retry database connection
func connectWithRetry(dsn string) (*gorm.DB, error) {
	var db *gorm.DB
	var err error

	for i := 0; i < 10; i++ {
		db, err = gorm.Open(postgres.Open(dsn), &gorm.Config{})
		if err == nil {
			sqlDB, err2 := db.DB()
			if err2 == nil {
				if err = sqlDB.Ping(); err == nil {
					log.Println("Database connection successful")
					return db, nil
				}
			} else {
				err = err2
			}
		}

		log.Printf("Database connection failed, retry %d/10...\n", i+1)
		time.Sleep(5 * time.Second)
	}

	return nil, err
}

// Connect to the database
func ConnectDB() {
	dsn := fmt.Sprintf(
		"host=%s user=%s password=%s dbname=%s port=%s sslmode=require",
		os.Getenv("DB_HOST"),
		os.Getenv("DB_USER"),
		os.Getenv("DB_PASSWORD"),
		os.Getenv("DB_NAME"),
		os.Getenv("DB_PORT"),
	)

	db, err := connectWithRetry(dsn)
	if err != nil {
		log.Fatal("ERROR: Unable to connect to the database:", err)
	}

	// Get sql.DB to configure the connection pool
	sqlDB, err := db.DB()
	if err != nil {
		log.Fatal("Error getting sql.DB:", err)
	}

	// Configure the connection pool
	sqlDB.SetMaxOpenConns(10)
	sqlDB.SetMaxIdleConns(5)
	sqlDB.SetConnMaxLifetime(time.Hour)

	// Run migrations and handle errors
	if err := db.AutoMigrate(&models.Task{}, &models.User{}); err != nil {
		log.Fatal("Migration failed:", err)
	}

	DB = db
	log.Println("Database ready!")
}
