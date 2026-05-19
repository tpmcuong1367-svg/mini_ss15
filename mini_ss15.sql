CREATE DATABASE IF NOT EXISTS mini_social_network;
USE mini_social_network;

-- 1. Bảng users
CREATE TABLE users (
    user_id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(50) NOT NULL UNIQUE,
    password VARCHAR(255) NOT NULL, -- Giả định đã được mã hóa ở tầng ứng dụng
    email VARCHAR(100) NOT NULL UNIQUE,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- 2. Bảng posts
CREATE TABLE posts (
    post_id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    content TEXT NOT NULL,
    like_count INT DEFAULT 0,
    comment_count INT DEFAULT 0,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (user_id) REFERENCES users(user_id)
) ENGINE=InnoDB;

ALTER TABLE posts ADD FULLTEXT INDEX idx_posts_content (content);

-- 3. Bảng comments
CREATE TABLE comments (
    comment_id INT AUTO_INCREMENT PRIMARY KEY,
    post_id INT NOT NULL,
    user_id INT NOT NULL,
    content TEXT NOT NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (post_id) REFERENCES posts(post_id),
    FOREIGN KEY (user_id) REFERENCES users(user_id)
) ENGINE=InnoDB;

-- 4. Bảng likes
CREATE TABLE likes (
    like_id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    post_id INT NOT NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (user_id) REFERENCES users(user_id),
    FOREIGN KEY (post_id) REFERENCES posts(post_id),
    -- Đảm bảo một người dùng chỉ có thể thích một bài viết tối đa một lần
    CONSTRAINT unique_user_post_like UNIQUE (user_id, post_id)
) ENGINE=InnoDB;

-- 5. Bảng friends
CREATE TABLE friends (
    friendship_id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    friend_id INT NOT NULL,
    status VARCHAR(20) DEFAULT 'pending',
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (user_id) REFERENCES users(user_id),
    FOREIGN KEY (friend_id) REFERENCES users(user_id),
    -- Ràng buộc không tự kết bạn với chính mình
    CONSTRAINT chk_not_self_friending CHECK (user_id != friend_id),
    -- Ràng buộc trạng thái hợp lệ
    CONSTRAINT chk_friendship_status CHECK (status IN ('pending', 'accepted'))
) ENGINE=InnoDB;

ALTER TABLE friends ADD UNIQUE INDEX idx_unique_friendship 
((LEAST(user_id, friend_id)), (GREATEST(user_id, friend_id)));

-- 6. Bảng post_logs (Yêu cầu mở rộng - Nhật ký lưu vết)
CREATE TABLE post_logs (
    log_id INT AUTO_INCREMENT PRIMARY KEY,
    post_id INT NOT NULL,
    post_content TEXT NOT NULL,
    deleted_at DATETIME DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- cn1:
CREATE OR REPLACE VIEW view_user_info AS
SELECT 
    user_id, 
    username, 
    email, 
    created_at
FROM users;

-- cn2:
DELIMITER $$
CREATE PROCEDURE sp_add_user(
    IN p_username VARCHAR(50),
    IN p_password VARCHAR(255),
    IN p_email VARCHAR(100)
)
BEGIN
    IF EXISTS (SELECT 1 FROM users WHERE username = p_username) THEN
        SIGNAL SQLSTATE '45000' 
        SET MESSAGE_TEXT = 'Lỗi: Tên đăng nhập (username) đã tồn tại!';
    ELSEIF EXISTS (SELECT 1 FROM users WHERE email = p_email) THEN
        SIGNAL SQLSTATE '45000' 
        SET MESSAGE_TEXT = 'Lỗi: Email này đã được đăng ký!';
    ELSE
        INSERT INTO users (username, password, email) 
        VALUES (p_username, p_password, p_email);
    END IF;
END$$
DELIMITER ;

-- cn 4:
DELIMITER $$
CREATE PROCEDURE sp_user_activity_report()
BEGIN
    SELECT 
        u.user_id,
        u.username,
        COUNT(DISTINCT p.post_id) AS total_posts,
        COUNT(DISTINCT l.like_id) AS total_likes_given,
        COUNT(DISTINCT c.comment_id) AS total_comments_written
    FROM users u
    LEFT JOIN posts p ON u.user_id = p.user_id
    LEFT JOIN likes l ON u.user_id = l.user_id
    LEFT JOIN comments c ON u.user_id = c.user_id
    GROUP BY u.user_id, u.username;
END$$
DELIMITER ;

-- cn 5:
DELIMITER $$

CREATE PROCEDURE sp_delete_user(
    IN p_user_id INT
)
BEGIN
    DECLARE sql_error INT DEFAULT FALSE;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET sql_error = TRUE;
    START TRANSACTION;
    DELETE FROM likes WHERE user_id = p_user_id 
       OR post_id IN (SELECT post_id FROM posts WHERE user_id = p_user_id);
    DELETE FROM comments WHERE user_id = p_user_id 
       OR post_id IN (SELECT post_id FROM posts WHERE user_id = p_user_id);
    DELETE FROM friends WHERE user_id = p_user_id OR friend_id = p_user_id;
    DELETE FROM posts WHERE user_id = p_user_id;
    DELETE FROM users WHERE user_id = p_user_id;
    IF sql_error THEN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Giao dịch thất bại! Đã khôi phục dữ liệu ban đầu (Rollback).';
    ELSE
        COMMIT;
    END IF;
END $$

DELIMITER ;

-- cn 3
DELIMITER $$
CREATE TRIGGER tg_after_like_insert
AFTER INSERT ON likes
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET like_count = like_count + 1 
    WHERE post_id = NEW.post_id;
END$$
CREATE TRIGGER tg_after_like_delete
AFTER DELETE ON likes
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET like_count = CASE WHEN like_count > 0 THEN like_count - 1 ELSE 0 END
    WHERE post_id = OLD.post_id;
END$$
CREATE TRIGGER tg_after_comment_insert
AFTER INSERT ON comments
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET comment_count = comment_count + 1 
    WHERE post_id = NEW.post_id;
END$$
CREATE TRIGGER tg_after_comment_delete
AFTER DELETE ON comments
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET comment_count = CASE WHEN comment_count > 0 THEN comment_count - 1 ELSE 0 END
    WHERE post_id = OLD.post_id;
END$$
DELIMITER ;


-- cn 6
DELIMITER $$
CREATE TRIGGER tg_before_friend_insert
BEFORE INSERT ON friends
FOR EACH ROW
BEGIN
    IF NEW.user_id = NEW.friend_id THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Lỗi nghiệp vụ: Bạn không thể tự kết bạn với chính mình!';
    END IF;
    IF EXISTS (
        SELECT 1 FROM friends 
        WHERE (user_id = NEW.user_id AND friend_id = NEW.friend_id)
           OR (user_id = NEW.friend_id AND friend_id = NEW.user_id)
    ) THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Lỗi nghiệp vụ: Lời mời kết bạn hoặc quan hệ này đã tồn tại trong hệ thống!';
    END IF;
END$$
DELIMITER ;